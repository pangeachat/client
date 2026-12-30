// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/routes/world/user_cluster_view_model.dart';

/// The view model only reads [updateDispatcher] off the analytics service, so a
/// bare dispatcher stands in for the whole service — no DB, no sync.
class _FakeAnalyticsService implements AnalyticsDataService {
  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const _profileRoute = '/client/v3/profile/%40test%3AfakeServer.notExisting';
const _userId = '@test:fakeServer.notExisting';

/// Long enough to land several signals in. The tests that use it run on a fake
/// clock: on a real one, a loaded machine let the timer fire between steps the
/// test meant to be back to back.
const _quietPeriod = Duration(milliseconds: 80);

/// One profile fetch the test completes by hand; [fromServer] records whether
/// the view model let the SDK answer from its cache.
class _ManualFetch {
  final Completer<Profile> completer = Completer();
  final bool fromServer;
  _ManualFetch({required this.fromServer});
}

/// A client whose own-profile fetches complete only when the test says so, to
/// pin down what the view model does with signals that land mid-fetch.
class _ManualProfileClient extends Client {
  _ManualProfileClient({required super.database})
    : super('Cluster avatar coalescing test');

  final List<_ManualFetch> fetches = [];

  /// Null once the test signs the account out.
  String? signedInUserId = _userId;

  @override
  String? get userID => signedInUserId;

  // fetchOwnProfile funnels into this, so the override sees every fetch.
  @override
  Future<Profile> getProfileFromUserId(
    String userId, {
    bool? getFromRooms,
    bool? cache,
    Duration timeout = const Duration(seconds: 30),
    Duration maxCacheAge = const Duration(days: 1),
  }) {
    final fetch = _ManualFetch(fromServer: maxCacheAge == Duration.zero);
    fetches.add(fetch);
    return fetch.completer.future;
  }
}

/// Waits for [notifier] to change, then returns. The reload it waits on goes
/// through the fake HTTP server and the SDK's sqflite cache on real async, which
/// under `--concurrency=4` on a loaded CI runner can outlast one
/// `pumpEventQueue()` (#10020). Returns at the timeout without a change, so the
/// caller's own expect reports the value the notifier was left on.
Future<void> _nextChange(
  ValueListenable<Object?> notifier, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final changed = Completer<void>();
  void listener() {
    if (!changed.isCompleted) changed.complete();
  }

  notifier.addListener(listener);
  try {
    await changed.future.timeout(timeout, onTimeout: () {});
  } finally {
    notifier.removeListener(listener);
  }
}

Future<MatrixSdkDatabase> _inMemoryDatabase() async => MatrixSdkDatabase.init(
  'test',
  // sqflite hands the same open instance back per path, so without this
  // every test would share (and inherit the cache of) one DB.
  database: await databaseFactoryFfi.openDatabase(
    ':memory:',
    options: OpenDatabaseOptions(singleInstance: false),
  ),
  sqfliteFactory: databaseFactoryFfi,
);

/// #8330 — a profile picture changed from the settings page must reach the
/// cluster avatar, which stays mounted and so never refetches on its own.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The view model reaches ActivityPlanRepo, whose cache opens GetStorage.
  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('cluster_avatar');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
  });

  test('own profile update reloads the cluster avatar', () async {
    final api = FakeMatrixApi();
    final routes = api.api['GET']!;
    routes['/.well-known/matrix/client'] = (_) => {};
    routes[_profileRoute] = (_) => {'avatar_url': 'mxc://server/first'};

    final client = Client(
      'Cluster avatar test',
      httpClient: api,
      database: await _inMemoryDatabase(),
    );
    await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
    await client.login(
      LoginType.mLoginToken,
      identifier: AuthenticationUserIdentifier(user: '@alice:example.invalid'),
      password: '1234',
    );

    final viewModel = WorldUserClusterViewModel(
      analyticsService: _FakeAnalyticsService(),
      client: client,
    );
    addTearDown(viewModel.dispose);

    final firstLoad = _nextChange(viewModel.avatarUrl);
    viewModel.reloadProfile();
    await firstLoad;
    expect(viewModel.avatarUrl.value.toString(), 'mxc://server/first');

    // Only the server has the new picture — the SDK's cache still says first.
    routes[_profileRoute] = (_) => {'avatar_url': 'mxc://server/second'};

    // Someone else's change leaves our circle alone.
    // A wrong reload would take the same slow path as a right one, so give it
    // time to land before deciding it never came.
    final noReload = _nextChange(
      viewModel.avatarUrl,
      timeout: const Duration(seconds: 2),
    );
    client.onUserProfileUpdate.add('@someone:else.invalid');
    await noReload;
    expect(viewModel.avatarUrl.value.toString(), 'mxc://server/first');

    final reload = _nextChange(viewModel.avatarUrl);
    client.onUserProfileUpdate.add(client.userID!);
    await reload;
    expect(viewModel.avatarUrl.value.toString(), 'mxc://server/second');
  });

  // A fetch already in flight may have left before the change reached the
  // server, so signals that land during it can't just be dropped — but a burst
  // of them (one member event per joined room) must not fan out into a fetch
  // apiece either: exactly one follow-up fetch, once the burst goes quiet.
  test('updates during a fetch fold into one follow-up fetch', () async {
    final client = _ManualProfileClient(database: await _inMemoryDatabase());
    fakeAsync((async) {
      final viewModel = WorldUserClusterViewModel(
        analyticsService: _FakeAnalyticsService(),
        client: client,
        profileRefreshQuietPeriod: _quietPeriod,
      );
      addTearDown(viewModel.dispose);

      viewModel.reloadProfile();
      expect(client.fetches, hasLength(1));
      expect(
        client.fetches[0].fromServer,
        isFalse,
        reason: 'first load: cache',
      );

      for (var i = 0; i < 3; i++) {
        client.onUserProfileUpdate.add(_userId);
      }
      async.flushMicrotasks();
      expect(client.fetches, hasLength(1), reason: 'burst waits on the fetch');

      client.fetches[0].completer.complete(
        Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/stale')),
      );
      async.flushMicrotasks();
      expect(viewModel.avatarUrl.value.toString(), 'mxc://server/stale');
      expect(client.fetches, hasLength(1), reason: 'burst not yet quiet');

      async.elapse(_quietPeriod * 2);
      expect(
        client.fetches,
        hasLength(2),
        reason: 'one follow-up for the burst',
      );
      // The SDK just cached the stale answer as fresh; the follow-up must not
      // be served from it.
      expect(client.fetches[1].fromServer, isTrue);

      client.fetches[1].completer.complete(
        Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/fresh')),
      );
      async.elapse(_quietPeriod * 2);
      expect(viewModel.avatarUrl.value.toString(), 'mxc://server/fresh');
      expect(
        client.fetches,
        hasLength(2),
        reason: 'nothing pending, no refetch',
      );
    });
  });

  test('a burst of signals costs one leading and one trailing fetch', () async {
    final client = _ManualProfileClient(database: await _inMemoryDatabase());
    fakeAsync((async) {
      final viewModel = WorldUserClusterViewModel(
        analyticsService: _FakeAnalyticsService(),
        client: client,
        profileRefreshQuietPeriod: _quietPeriod,
      );
      addTearDown(viewModel.dispose);

      // The first signal — the profile page's own announcement — fetches at
      // once, from the server, so a local edit shows immediately.
      client.onUserProfileUpdate.add(_userId);
      async.flushMicrotasks();
      expect(client.fetches, hasLength(1));
      expect(client.fetches[0].fromServer, isTrue);
      client.fetches[0].completer.complete(
        Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/new')),
      );
      async.flushMicrotasks();
      expect(viewModel.avatarUrl.value.toString(), 'mxc://server/new');

      // The member-event burst — one per joined room, each landing before the
      // stream has been quiet for long — folds into a single trailing fetch.
      for (var i = 0; i < 20; i++) {
        client.onUserProfileUpdate.add(_userId);
        async.elapse(_quietPeriod ~/ 4);
      }
      expect(client.fetches, hasLength(1), reason: 'burst still running');
      async.elapse(_quietPeriod * 2);
      expect(client.fetches, hasLength(2), reason: 'one trailing fetch');
      expect(client.fetches[1].fromServer, isTrue);
      client.fetches[1].completer.complete(
        Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/new')),
      );
      async.elapse(_quietPeriod * 2);
      expect(client.fetches, hasLength(2), reason: 'burst fully drained');
    });
  });

  // CLIENT-EQ4 (#9060): the signal is legitimate while signed in, but its
  // trailing fetch fires a quiet period later — after a logout, on a client
  // whose user id is gone.
  test('a trailing fetch that fires after sign-out is skipped', () async {
    final client = _ManualProfileClient(database: await _inMemoryDatabase());
    fakeAsync((async) {
      final viewModel = WorldUserClusterViewModel(
        analyticsService: _FakeAnalyticsService(),
        client: client,
        profileRefreshQuietPeriod: _quietPeriod,
      );
      addTearDown(viewModel.dispose);

      client.onUserProfileUpdate.add(_userId);
      async.flushMicrotasks();
      expect(client.fetches, hasLength(1));
      // A second signal lands mid-fetch and is deferred to a trailing fetch.
      client.onUserProfileUpdate.add(_userId);
      async.flushMicrotasks();
      client.fetches[0].completer.complete(
        Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/new')),
      );
      async.flushMicrotasks();

      client.signedInUserId = null;
      async.elapse(_quietPeriod * 2);
      expect(client.fetches, hasLength(1), reason: 'no fetch once signed out');
    });
  });

  test('a fetch that lands after dispose is dropped', () async {
    final client = _ManualProfileClient(database: await _inMemoryDatabase());
    final viewModel = WorldUserClusterViewModel(
      analyticsService: _FakeAnalyticsService(),
      client: client,
    );

    viewModel.reloadProfile();
    viewModel.dispose();
    client.fetches.single.completer.complete(
      Profile(userId: _userId, avatarUrl: Uri.parse('mxc://server/late')),
    );
    // A disposed ValueNotifier throws on write; reaching here means it wasn't.
    await pumpEventQueue();
  });
}
