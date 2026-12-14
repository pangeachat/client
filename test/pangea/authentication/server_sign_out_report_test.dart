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

  void syncAnswered(Map<String, Object?> body) => client.onSyncStatus.add(
    SyncStatusUpdate(
      SyncStatus.error,
      error: SdkError(exception: MatrixException.fromJson(body)),
    ),
  );

  group('a sync answered with an unknown token', () {
    late Future<void> Function() stopWatching;
    setUp(() => stopWatching = client.watchUnknownTokenSignOut());
    tearDown(() => stopWatching());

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
      await sentry.expectNoReport(() async {
        syncAnswered(unknownToken);
        client.onLoginStateChanged.add(LoginState.loggedIn);
        signedOut();
      });
    });

    test('without a sign-out is not reported', () async {
      await sentry.expectNoReport(() async => syncAnswered(unknownToken));
    });

    test('is not reported when it is a soft logout, which renews', () async {
      await sentry.expectNoReport(() async {
        syncAnswered({...unknownToken, 'soft_logout': true});
        signedOut();
      });
    });

    test('is not reported for other sync errors', () async {
      await sentry.expectNoReport(() async {
        syncAnswered({'errcode': 'M_LIMIT_EXCEEDED'});
        signedOut();
      });
    });

    test('is not reported after the person chose to sign out', () async {
      client.markSignOutChosen();
      await sentry.expectNoReport(() async {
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

    test('the server refuses is reported and still fails', () async {
      api.api['POST']!['/client/v3/refresh'] = (_) => {
        'errcode': 'M_FORBIDDEN',
        'error': "refresh token isn't valid anymore",
      };

      late Future<void> renewal;
      final event = await sentry.capture(() {
        renewal = client.refreshAccessTokenReportingRefusal();
        renewal.ignore();
      });

      await expectLater(renewal, throwsA(isA<MatrixException>()));
      expect(event.throwable, isA<ServerSignOutException>());
      expect(event.breadcrumbs?.last.data?['reason'], 'refusedRenewal');
      expect(
        event.breadcrumbs?.last.data?['error'],
        "refresh token isn't valid anymore",
      );
    });

    test(
      'Synapse refuses with an unknown token inside the sync loop: one report',
      () async {
        final stopWatching = client.watchUnknownTokenSignOut();
        addTearDown(stopWatching);
        final refusal = {
          'errcode': 'M_UNKNOWN_TOKEN',
          'error': 'Invalid refresh token',
        };
        api.api['POST']!['/client/v3/refresh'] = (_) => refusal;

        final event = await sentry.capture(() async {
          await client.refreshAccessTokenReportingRefusal().catchError((_) {});
        });

        expect(event.breadcrumbs?.last.data?['reason'], 'refusedRenewal');
        expect(event.tags?['sign_out_reason'], 'refusedRenewal');
        // The SDK signs out, then hands the refusal back as the sync's error.
        await sentry.expectNoReport(() async {
          signedOut();
          syncAnswered(refusal);
          signedOut();
        });
      },
    );

    test('that succeeds is not reported', () async {
      await sentry.expectNoReport(client.refreshAccessTokenReportingRefusal);
    });
  });
}
