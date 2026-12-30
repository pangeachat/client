import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/authentication/server_sign_out_report.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';

/// #10070: the homeserver ending a session left no trace, because the SDK
/// signs out on its own and only writes console lines.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SentryCaptureHarness sentry;
  late FakeMatrixApi api;
  late Client client;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
    api = FakeMatrixApi();
    client = await getTestClient(httpClient: api);
  });

  tearDown(() async {
    await client.abortSync();
    await sentry.close();
  });

  void signedOut() => client.onLoginStateChanged.add(LoginState.loggedOut);

  /// [SentryCaptureHarness.expectNoReport] for work that adds stream events.
  /// The harness sends its sentinel as soon as [work] returns, but stream
  /// events reach their listeners later, so a report they cause could land
  /// after the sentinel. A zero timer runs only once every pending microtask
  /// has: the events are delivered and any report is on its way first.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> expectNoReport(FutureOr<void> Function() work) =>
      sentry.expectNoReport(() async {
        await work();
        await settle();
      });

  void syncAnswered(Map<String, Object?> body) => client.onSyncStatus.add(
    SyncStatusUpdate(
      SyncStatus.error,
      error: SdkError(exception: MatrixException.fromJson(body)),
    ),
  );

  late Future<void> Function() stopWatching;
  setUp(() => stopWatching = client.watchServerSignOut());
  tearDown(() => stopWatching());

  group('a sync answered with an unknown token', () {
    const unknownToken = {
      'errcode': 'M_UNKNOWN_TOKEN',
      'error': 'Invalid access token passed.',
      'soft_logout': false,
    };

    test('then a sign-out is reported with what the server sent', () async {
      final event = await sentry.capture(() {
        syncAnswered(unknownToken);
        signedOut();
      });

      expect(event.throwable, isA<ServerSignOutException>());
      expect(event.level, SentryLevel.warning);
      expect(event.breadcrumbs?.last.data, {
        'reason': 'unknownToken',
        'errcode': 'M_UNKNOWN_TOKEN',
        'error': 'Invalid access token passed.',
        'status': null,
      });
    });

    test('is not reported when the session is kept, as with a token another '
        'tab renewed', () async {
      await expectNoReport(() async {
        syncAnswered(unknownToken);
        await settle();
        // The SDK took the other tab's token, so the next sync completes.
        client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.finished));
        await settle();
        // Much later, an unrelated sign-out.
        signedOut();
      });
    });

    test('without a sign-out is not reported', () async {
      await expectNoReport(() async => syncAnswered(unknownToken));
    });

    test('is not reported when it is a soft logout, which renews', () async {
      await expectNoReport(() async {
        syncAnswered({...unknownToken, 'soft_logout': true});
        signedOut();
      });
    });

    test('is not reported for other sync errors', () async {
      await expectNoReport(() async {
        syncAnswered({'errcode': 'M_LIMIT_EXCEEDED'});
        signedOut();
      });
    });

    test('is not reported after the person chose to sign out', () async {
      client.markSignOutChosen();
      await expectNoReport(() async {
        syncAnswered(unknownToken);
        signedOut();
      });
    });
  });

  group('a renewal', () {
    setUp(() async {
      final stored = await client.database.getClient(client.clientName);
      if (stored?['refresh_token'] == null) {
        await client.database.updateClient(
          client.homeserver.toString(),
          client.accessToken!,
          null,
          'refresh-token',
          client.userID!,
          client.deviceID,
          client.deviceName,
          client.prevBatch,
          null,
        );
      }
    });

    test(
      'the server refuses, then a sign-out, is reported; the renewal still fails',
      () async {
        api.api['POST']!['/client/v3/refresh'] = (_) => {
          'errcode': 'M_FORBIDDEN',
          'error': "refresh token isn't valid anymore",
        };

        late Future<void> renewal;
        final event = await sentry.capture(() async {
          renewal = client.refreshAccessTokenReportingRefusal();
          renewal.ignore();
          await renewal.catchError((_) {});
          signedOut();
        });

        await expectLater(renewal, throwsA(isA<MatrixException>()));
        expect(event.throwable, isA<ServerSignOutException>());
        expect(event.breadcrumbs?.last.data?['reason'], 'refusedRenewal');
        expect(
          event.breadcrumbs?.last.data?['error'],
          "refresh token isn't valid anymore",
        );
      },
    );

    test(
      'Synapse refuses with an unknown token inside the sync loop: one report',
      () async {
        final refusal = {
          'errcode': 'M_UNKNOWN_TOKEN',
          'error': 'Invalid refresh token',
        };
        api.api['POST']!['/client/v3/refresh'] = (_) => refusal;

        // The SDK signs out, then hands the refusal back as the sync's error
        // and clears again.
        final event = await sentry.capture(() async {
          await client.refreshAccessTokenReportingRefusal().catchError((_) {});
          signedOut();
        });
        await expectNoReport(() async {
          syncAnswered(refusal);
          signedOut();
        });

        expect(event.breadcrumbs?.last.data?['reason'], 'refusedRenewal');
        expect(event.tags?['sign_out_reason'], 'refusedRenewal');
      },
    );

    test('refused but kept, as when the SDK takes another tab\'s token, is not '
        'reported', () async {
      api.api['POST']!['/client/v3/refresh'] = (_) => {
        'errcode': 'M_UNKNOWN_TOKEN',
        'error': 'Invalid refresh token',
      };
      await expectNoReport(() async {
        await client.refreshAccessTokenReportingRefusal().catchError((_) {});
        client.onLoginStateChanged.add(LoginState.loggedIn);
        signedOut();
      });
    });

    test('that succeeds is not reported', () async {
      await expectNoReport(client.refreshAccessTokenReportingRefusal);
    });
  });

  group('a chosen sign-out', () {
    final deleted = <String>[];
    final original = ServerSignOutReportExtension.deleteSessionBackup;
    setUp(() {
      deleted.clear();
      ServerSignOutReportExtension.deleteSessionBackup = (name) async =>
          deleted.add(name);
    });
    tearDown(() => ServerSignOutReportExtension.deleteSessionBackup = original);

    test('deletes the session backup before the logout', () async {
      client.markSignOutChosen();
      await settle();

      expect(deleted, [
        client.clientName,
      ], reason: 'else a failed database restores a session the learner ended');
    });

    test('whose backup cannot be deleted is reported as a warning', () async {
      ServerSignOutReportExtension.deleteSessionBackup = (_) async =>
          throw Exception('keychain locked');

      final event = await sentry.capture(() async {
        client.markSignOutChosen();
        await settle();
      });

      expect(event.level, SentryLevel.warning);
    });
  });
}
