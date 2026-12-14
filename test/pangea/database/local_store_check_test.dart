import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/extensions/local_store_check_extension.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';

/// #10070: a web tab started from a copy of the account that had a sync
/// position but had lost joined courses and the saved settings. Later syncs
/// carry only changes, so they never came back, and a marker in the copy
/// (push rules) did come back at the next start. The check compares the copy
/// with the server instead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const course = '!course:fakeServer.notExisting';
  const joinedRoomsPath = '/client/v3/joined_rooms';
  const profilePath =
      '/client/v3/user/%40test%3AfakeServer.notExisting/account_data/profile';

  late SentryCaptureHarness sentry;
  late FakeMatrixApi api;
  late Client client;
  late List<String> requests;
  late int cacheClears;
  StreamSubscription? cacheClearSub;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
    LocalStoreCheckExtension.syncWait = const Duration(milliseconds: 50);
    requests = [];
    api = FakeMatrixApi();
    api.api['GET']![joinedRoomsPath] = (_) {
      requests.add('joined_rooms');
      return {
        'joined_rooms': [course],
      };
    };
    api.api['GET']![profilePath] = (_) {
      requests.add('profile');
      return {
        'user_settings': {'target_language': 'es'},
      };
    };
    client = await getTestClient(httpClient: api);
    expect(client.prevBatch, isNotNull, reason: 'the copy has synced');
    cacheClears = 0;
    cacheClearSub = client.onCacheCleared.stream.listen((_) => cacheClears++);
  });

  tearDown(() async {
    await cacheClearSub?.cancel();
    await client.abortSync();
    await sentry.close();
  });

  void hasCourse() => client.rooms.add(Room(id: course, client: client));
  Future<void> hasStoredProfile() =>
      client.database.storeAccountData('profile', {
        'user_settings': {'target_language': 'es'},
      });

  test('a complete copy is left alone, with one request', () async {
    hasCourse();
    await hasStoredProfile();

    await sentry.expectNoReport(() async {
      expect(await client.reloadIfLocalStoreIncomplete(), isFalse);
    });
    expect(cacheClears, 0);
    expect(requests, ['joined_rooms']);
  });

  test('a copy missing a joined course loads the account again', () async {
    await hasStoredProfile();

    late Future<bool> reloaded;
    final event = await sentry.capture(
      () => reloaded = client.reloadIfLocalStoreIncomplete(),
    );

    expect(await reloaded, isTrue);
    expect(cacheClears, 1);
    expect(event.throwable, isA<IncompleteLocalStoreException>());
    expect(event.level, SentryLevel.warning);
    expect(event.breadcrumbs?.last.data, {
      'missing_room_count': 1,
      'missing_settings': false,
    });
  });

  test(
    'a copy missing the saved settings the server has loads the account again',
    () async {
      hasCourse();
      // Filled in memory by code that read the server (#10068), but not in
      // the stored copy.
      client.accountData['profile'] = BasicEvent(type: 'profile', content: {});

      late Future<bool> reloaded;
      final event = await sentry.capture(
        () => reloaded = client.reloadIfLocalStoreIncomplete(),
      );

      expect(await reloaded, isTrue);
      expect(cacheClears, 1);
      expect(event.throwable, isA<IncompleteLocalStoreException>());
      expect(requests, ['joined_rooms', 'profile', 'joined_rooms', 'profile']);
    },
  );

  test('settings saved while the check runs are not a gap', () async {
    hasCourse();
    var first = true;
    api.api['GET']![profilePath] = (_) {
      requests.add('profile');
      if (first) {
        first = false;
        // A first save of the settings: the next sync stores it.
        Timer(const Duration(milliseconds: 5), () async {
          await hasStoredProfile();
          client.onSync.add(SyncUpdate(nextBatch: 'next'));
        });
      }
      return {'user_settings': {}};
    };

    await sentry.expectNoReport(() async {
      expect(await client.reloadIfLocalStoreIncomplete(), isFalse);
    });
    expect(cacheClears, 0);
  });

  test(
    'a failed request reloads nothing, and a later call tries again',
    () async {
      hasCourse();
      await hasStoredProfile();
      api.api['GET']![joinedRoomsPath] = (_) {
        requests.add('joined_rooms');
        return {'errcode': 'M_UNKNOWN', 'error': 'server error'};
      };

      await expectLater(
        client.reloadIfLocalStoreIncomplete(),
        throwsA(isA<MatrixException>()),
      );
      expect(cacheClears, 0);

      api.api['GET']![joinedRoomsPath] = (_) {
        requests.add('joined_rooms');
        return {
          'joined_rooms': [course],
        };
      };
      expect(await client.reloadIfLocalStoreIncomplete(), isFalse);
      expect(requests, ['joined_rooms', 'joined_rooms']);
    },
  );

  test('no saved settings on the server either is not a gap', () async {
    hasCourse();
    api.api['GET']![profilePath] = (_) {
      requests.add('profile');
      return {'errcode': 'M_NOT_FOUND', 'error': 'not found'};
    };

    await sentry.expectNoReport(() async {
      expect(await client.reloadIfLocalStoreIncomplete(), isFalse);
    });
    expect(cacheClears, 0);
  });

  test('a course that arrives in the next sync is not a gap', () async {
    await hasStoredProfile();
    var first = true;
    api.api['GET']![joinedRoomsPath] = (_) {
      requests.add('joined_rooms');
      if (first) {
        first = false;
        // Joined while the request was out: the next sync brings it.
        Timer(const Duration(milliseconds: 5), () {
          hasCourse();
          client.onSync.add(SyncUpdate(nextBatch: 'next'));
        });
      }
      return {
        'joined_rooms': [course],
      };
    };

    await sentry.expectNoReport(() async {
      expect(await client.reloadIfLocalStoreIncomplete(), isFalse);
    });
    expect(cacheClears, 0);
    expect(requests, ['joined_rooms', 'joined_rooms']);
  });

  test('an account is checked once per session', () async {
    hasCourse();
    await hasStoredProfile();

    final results = await Future.wait([
      client.reloadIfLocalStoreIncomplete(),
      client.reloadIfLocalStoreIncomplete(),
    ]);
    expect(await client.reloadIfLocalStoreIncomplete(), isFalse);

    expect(results, [false, false]);
    expect(requests, ['joined_rooms']);
  });
}
