import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_history_load.dart';
import 'package:fluffychat/features/analytics_data/analytics_settings_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_events.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/features/user/public_profile_model.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart' as pangea;
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import 'analytics_fixtures.dart';

const _profileFieldRoute =
    '/client/unstable/uk.tcpip.msc4133/profile/'
    '%40test%3AfakeServer.notExisting/${PangeaEventTypes.profileAnalytics}';

/// Holds every public-profile PUT open until released, so a test can have one
/// genuinely stalled — not failed — while init runs.
class _GatedProfileApi extends FakeMatrixApi {
  Completer<void>? gate;
  final List<Map<String, dynamic>> puts = [];

  @override
  FutureOr<http.Response> mockIntercept(http.Request request) async {
    if (request.method == 'PUT' &&
        request.url.path.endsWith(_profileFieldRoute)) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      puts.add(body[PangeaEventTypes.profileAnalytics] as Map<String, dynamic>);
      if (gate != null) await gate!.future;
    }
    // The history read asks the server, which [FakeMatrixApi] answers for
    // none of these rooms.
    if (request.method == 'GET' && request.url.path.endsWith('/messages')) {
      return _historyPage(request);
    }
    return super.mockIntercept(request);
  }

  /// The construct events the analytics room holds, newest first.
  List<Map<String, dynamic>> history = [];

  /// Where each history read asked to start from, in order.
  final List<String?> historyReadsFrom = [];

  /// The history read, counted from 1, that the server refuses.
  int? refusedHistoryRead;

  /// The error code of that refusal, sent with a 429. Null is a 500.
  String? refusalCode;

  /// Called as each history read arrives, with its count from 1.
  void Function(int read)? onHistoryRead;

  http.Response _historyPage(http.Request request) {
    final query = request.url.queryParameters;
    historyReadsFrom.add(query['from']);
    onHistoryRead?.call(historyReadsFrom.length);
    if (historyReadsFrom.length == refusedHistoryRead) {
      return http.Response(
        jsonEncode({'errcode': refusalCode ?? 'M_UNKNOWN', 'error': 'refused'}),
        refusalCode == null ? 500 : 429,
      );
    }
    final from = int.tryParse(query['from'] ?? '0');
    if (from == null) {
      return http.Response(
        jsonEncode({'errcode': 'M_INVALID_PARAM', 'error': 'bad token'}),
        400,
      );
    }
    final end = min(from + int.parse(query['limit']!), history.length);
    return http.Response(
      jsonEncode({
        'start': '$from',
        'chunk': history.sublist(min(from, history.length), end),
        if (end < history.length) 'end': '$end',
      }),
      200,
    );
  }
}

/// [count] construct events as the server returns them, newest first, each
/// with one use. The [repeated] events from [repeatedFrom], the oldest unless
/// given, are all of `casa`, enough to pass a word's XP limit on their own,
/// and it is used again in the newest event. One word is used in two casings.
List<Map<String, dynamic>> _serverHistory(
  int count, {
  int repeated = 30,
  int repeatedFrom = 0,
}) => [
  for (var i = count - 1; i >= 0; i--)
    {
      'type': PangeaEventTypes.construct,
      'event_id': '\$history$i',
      'sender': testUserId,
      'origin_server_ts': at(i).millisecondsSinceEpoch,
      'content': ConstructAnalyticsModel(
        uses: [
          use(
            lemma:
                (i >= repeatedFrom && i < repeatedFrom + repeated) ||
                    i == count - 1
                ? 'casa'
                : i == count - 2
                ? 'Palabra${count - 3}'
                : 'palabra$i',
            ts: at(i),
          ),
        ],
      ).toJson(),
    },
];

/// The analytics INIT path — the one path in this service that runs before
/// `initCompleter` completes, and the one nothing could reach from a test.
///
/// #8592 put a read on it that awaited `initCompleter` itself, so
/// initialization waited on its own completion: analytics never finished
/// starting, every read gated on the same completer hung behind it, and the UI
/// sat on its loading state with no error and no Sentry event. The whole suite
/// stayed green throughout, because no test constructs a real
/// [AnalyticsDataService]. These tests exist so that class of defect fails
/// here instead of on a device.
///
/// Nothing on the init path publishes any more, so the stalled-publish test
/// below passes today no matter what. It is kept as a guard: it fails the
/// moment anything on that path starts awaiting a profile write again, which
/// has now happened twice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('analytics_init');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    // PangeaController builds a PLanguageStore, which reads its cache from
    // shared preferences on construction. Seeded as already fetched so the
    // learner's target language resolves to a model rather than null.
    SharedPreferences.setMockInitialValues({
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: [
          {
            'language_code': testLang,
            'language_name': 'Spanish',
            'l2_support': 'full',
          },
          {'language_code': 'en', 'language_name': 'English'},
        ],
      }),
    });
    await PLanguageStore.initialize();
  });

  /// A client that is NOT logged in, so `_initDatabase` opens the store and
  /// then parks waiting for login. That is exactly the state the init path
  /// runs in: store ready, `initCompleter` still open.
  Future<AnalyticsDataService> serviceMidInit() async {
    final client = Client(
      'testclient',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'init_path_test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    MatrixState.pangeaController = PangeaController(
      matrixState: FakeMatrixState(client),
    );

    final db = await freshDatabase();
    final service = AnalyticsDataService(
      client,
      databaseBuilder: (_) async => db,
    );
    await service.databaseReady.future;
    return service;
  }

  var storeSeq = 0;

  /// A LOGGED-IN service, so `_initAnalytics` actually runs. The other tests
  /// here reach the state init runs in; this drives init itself, which is the
  /// only way to see anything init awaits.
  ///
  /// [seed] fills the client and the store before the service starts.
  /// [firstOpen] runs before the store's first open, and [reopen] before every
  /// open after it. Only a reload opens it again, so a test can hold a reload
  /// there, or fail its open. An open after the first returns
  /// [reopenedStore], when given.
  /// [uncaught] collects what the service's first run throws: the service
  /// starts that run without awaiting it, as it does on production.
  Future<(AnalyticsDataService, _GatedProfileApi, AnalyticsDatabase)>
  loggedInService({
    Future<void> Function(Client client, AnalyticsDatabase db)? seed,
    Future<void> Function()? firstOpen,
    Future<void> Function()? reopen,
    AnalyticsDatabase? reopenedStore,
    List<Object>? uncaught,
  }) async {
    // A distinct store per call — a shared one carries the previous test's seed.
    final storeName = 'analytics_init_${storeSeq++}';

    final api = _GatedProfileApi();
    api.api['GET']!['/.well-known/matrix/client'] = (_) => {};
    api.api['PUT']![_profileFieldRoute] = (_) => {};

    final client = Client(
      'testclient',
      httpClient: api,
      database: await MatrixSdkDatabase.init(
        'init_path_logged_in',
        database: await databaseFactoryFfi.openDatabase(
          ':memory:',
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
    await client.login(
      LoginType.mLoginToken,
      identifier: AuthenticationUserIdentifier(user: 'test'),
      password: '1234',
    );

    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: pangea.Profile(
        userSettings: pangea.UserSettings(
          sourceLanguage: 'en',
          targetLanguage: testLang,
        ),
      ).toJson(),
    );

    MatrixState.pangeaController = PangeaController(
      matrixState: FakeMatrixState(client),
    );
    MatrixState.pangeaController.userController.setPublicProfile(
      PublicProfileModel(analytics: AnalyticsProfileModel()),
      userId: client.userID,
    );

    final db = await freshDatabase(name: storeName);
    await db.updateUserID(client.userID!);
    // A current language must be set or init treats the store as
    // uninitialized and hard-refreshes it.
    await db.updateCurrentLanguage(testLang);
    await seed?.call(client, db);

    var opened = false;
    AnalyticsDataService start() => AnalyticsDataService(
      client,
      databaseBuilder: (_) async {
        final first = !opened;
        opened = true;
        await (first ? firstOpen : reopen)?.call();
        return first ? db : reopenedStore ?? db;
      },
    );
    return (
      uncaught == null
          ? start()
          : runZonedGuarded(start, (e, _) => uncaught.add(e))!,
      api,
      db,
    );
  }

  /// Two reloads, the second asked for while the first runs: on production,
  /// two language updates reached the service 3 ms apart (#10008). Returns
  /// once the first reload has ended, with the second held at the store until
  /// [heldOpen] completes.
  ///
  /// [readerOfFirst] began waiting during the first reload. [initEnded] has
  /// one entry for each construct update sent from the first reload on:
  /// whether init had ended when the update arrived.
  Future<
    ({
      AnalyticsDataService service,
      Future<void> second,
      Future<void> readerOfFirst,
      Completer<void> heldOpen,
      List<bool> initEnded,
    })
  >
  secondReloadHeld() async {
    final reopens = StreamController<Completer<void>>();
    final heldReopens = StreamQueue(reopens.stream);
    final (service, _, _) = await loggedInService(
      reopen: () {
        final gate = Completer<void>();
        reopens.add(gate);
        return gate.future;
      },
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));

    final initEnded = <bool>[];
    service.updateDispatcher.constructUpdateStream.stream.listen(
      (_) => initEnded.add(!service.isInitializing),
    );

    final first = service.reinitialize();
    final readerOfFirst = service.initCompleter.future;
    (await heldReopens.next).complete();
    final second = service.reinitialize();
    await first.timeout(const Duration(seconds: 10));

    final heldOpen = await heldReopens.next.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('the second reload never reached the store'),
    );
    // Updates arrive a turn after they are sent.
    await pumpEventQueue();
    return (
      service: service,
      second: second,
      readerOfFirst: readerOfFirst,
      heldOpen: heldOpen,
      initEnded: initEnded,
    );
  }

  test('init completes even while another profile publish is stalled', () async {
    // Profile publishes are serialized behind one chain and the Matrix profile
    // PUT has no timeout, so anything init AWAITS that ends in a publish parks
    // init behind whatever else is publishing — and UserController.initialize
    // fires one off un-awaited on every startup. Awaiting reconciliation here
    // hung initialization outright, with initError null and no error state:
    // the #8592 failure reached through a different door.
    final (service, api, _) = await loggedInService();
    api.gate = Completer<void>();

    // Somebody else's publish, in flight and going nowhere.
    unawaited(
      MatrixState.pangeaController.userController.updateAnalyticsProfile(
        languageCode: testLang,
        level: 2,
      ),
    );

    await service.initCompleter.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail(
        'analytics init hung behind a stalled profile publish: something on '
        'the init path is awaiting a network write',
      ),
    );

    expect(service.initError, isNull);
    api.gate!.complete();
  });

  test('a read after sign-out says the store is closed', () async {
    // A null check here reported a read that nothing can prevent (#9972).
    final (service, _, _) = await loggedInService();
    await service.initCompleter.future.timeout(const Duration(seconds: 10));
    await service.dispose();

    final closedBySignOut = throwsA(
      isA<AnalyticsDatabaseClosedException>().having(
        (e) => e.closedBySignOut,
        'closedBySignOut',
        isTrue,
      ),
    );
    await expectLater(service.getLocalUseLanguages(), closedBySignOut);
    await expectLater(
      service.getAggregatedConstructs(ConstructTypeEnum.vocab, testLang),
      closedBySignOut,
    );
  });

  test('a reload asked for while another runs keeps init open until it has '
      'run', () async {
    // The first reload to end released every reader while the second was
    // still to rebuild the store (#10008).
    final reloads = await secondReloadHeld();

    expect(reloads.service.isInitializing, isTrue);
    expect(
      reloads.initEnded,
      isNot(contains(isTrue)),
      reason:
          'no update may tell the UI init has ended while a reload is '
          'still to run',
    );

    reloads.heldOpen.complete();
    await reloads.second.timeout(const Duration(seconds: 10));
  });

  test('overlapping reloads end init once, and release every reader', () async {
    // The second reload completed init a second time and threw "Future
    // already completed", and a reader of the first reload's completer
    // waited for good (#10008, CLIENT-F91).
    final reloads = await secondReloadHeld();
    reloads.heldOpen.complete();

    await reloads.second.timeout(const Duration(seconds: 10));
    await reloads.readerOfFirst.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('a reader of the first reload was never released'),
    );
    await pumpEventQueue();
    expect(
      reloads.initEnded,
      contains(isTrue),
      reason: 'the UI must hear that init has ended',
    );
    expect(reloads.service.initError, isNull);
    expect(reloads.service.initializedLanguage, testLang);
  });

  // Sign-out logs the client out, then deletes the store. Each entry ends a
  // held store open at another point of that.
  for (final (moment, signOut)
      in <
        (
          String,
          Future<void> Function(
            AnalyticsDataService service,
            AnalyticsDatabase store,
            Completer<void> heldOpen,
          ),
        )
      >[
        (
          'after logout, before sign-out starts',
          (service, _, heldOpen) async {
            heldOpen.complete();
            // The reload attaches what it opened, and waits for a login.
            await pumpEventQueue();
            await service.dispose();
          },
        ),
        (
          'while sign-out deletes the store',
          (service, store, heldOpen) async {
            final signedOut = service.dispose();
            for (var turn = 0; !store.isClosed && turn < 1000; turn++) {
              await Future<void>.delayed(Duration.zero);
            }
            expect(store.isClosed, isTrue, reason: 'sign-out never deleted it');
            heldOpen.complete();
            await signedOut;
          },
        ),
        (
          'once sign-out has deleted the store',
          (service, _, heldOpen) async {
            await service.dispose();
            heldOpen.complete();
          },
        ),
      ]) {
    test(
      'a reload whose store open ends $moment stops and deletes what it '
      'opened, and a reload queued behind it does not open the store',
      () async {
        // The open makes the store again, empty, for an account that has gone.
        // A reload that found the client logged out waited for a login that
        // never came, and the reload queued behind it and their readers waited
        // for good.
        final firstAtStore = Completer<void>();
        final heldOpen = Completer<void>();
        var reopens = 0;
        final reopened = await freshDatabase(name: 'analytics_reopened');
        final (service, _, store) = await loggedInService(
          reopen: () {
            if (reopens++ > 0) return Future.value();
            firstAtStore.complete();
            return heldOpen.future;
          },
          reopenedStore: reopened,
        );
        await service.initCompleter.future.timeout(const Duration(seconds: 10));

        final first = service.reinitialize();
        final reader = service.initCompleter.future;
        await firstAtStore.future.timeout(const Duration(seconds: 10));
        final second = service.reinitialize();
        final closedBySignOut = isA<AnalyticsDatabaseClosedException>().having(
          (e) => e.closedBySignOut,
          'closedBySignOut',
          isTrue,
        );
        // Listened to before sign-out, which they can end during.
        final reloadsEnd = [
          for (final reload in [first, second])
            expectLater(
              reload.timeout(const Duration(seconds: 10)),
              throwsA(closedBySignOut),
            ),
        ];

        await MatrixState.pangeaController.matrixState.client.logout();
        await signOut(service, store, heldOpen);

        await Future.wait(reloadsEnd);
        expect(reopens, 1, reason: 'the queued reload must not open the store');
        expect(reopened.isClosed, isTrue, reason: 'what it opened is deleted');
        await reader.timeout(
          const Duration(seconds: 10),
          onTimeout: () => fail('a reader of the reloads was never released'),
        );
        expect(service.initError, closedBySignOut);
      },
    );
  }

  test('a store that fails to open at start ends init with that error, a read '
      'says the store is closed, and a reload opens it', () async {
    // Init never ended, so every reader waited for good. Released, a reader
    // met a store that never opened, and so did the reload a screen asks for
    // on an init error.
    final failure = Exception('open failed');
    final uncaught = <Object>[];
    final (service, _, _) = await loggedInService(
      firstOpen: () async => throw failure,
      uncaught: uncaught,
    );

    await service.initCompleter.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('init never ended'),
    );
    expect(service.initError, same(failure));
    await pumpEventQueue();
    expect(uncaught, [same(failure)]);
    await expectLater(
      service.getLocalUseLanguages(),
      throwsA(
        isA<AnalyticsDatabaseClosedException>().having(
          (e) => e.closedBySignOut,
          'closedBySignOut',
          isFalse,
        ),
      ),
    );

    await service.reinitialize().timeout(const Duration(seconds: 10));
    expect(service.initError, isNull);
    expect(service.initializedLanguage, testLang);
  });

  test(
    'a reload asked for while the store first opens runs after that open',
    () async {
      // The reload read the open store's client, and there was none yet.
      final heldFirstOpen = Completer<void>();
      final (service, _, _) = await loggedInService(
        firstOpen: () => heldFirstOpen.future,
      );
      final reader = service.initCompleter.future;
      final reload = service.reinitialize();
      heldFirstOpen.complete();

      await reload.timeout(const Duration(seconds: 10));
      await reader.timeout(
        const Duration(seconds: 10),
        onTimeout: () => fail('a reader of the first init was never released'),
      );
      expect(service.initError, isNull);
      expect(service.initializedLanguage, testLang);
    },
  );

  test(
    'a burst of reloads runs only the one under way and the newest',
    () async {
      // A reload replaced by a newer one before it started still opened the
      // store and rebuilt it, for nothing: the newest loads what it would have.
      final firstAtStore = Completer<void>();
      final heldOpen = Completer<void>();
      var reopens = 0;
      final (service, _, _) = await loggedInService(
        reopen: () {
          if (reopens++ > 0) return Future.value();
          firstAtStore.complete();
          return heldOpen.future;
        },
      );
      await service.initCompleter.future.timeout(const Duration(seconds: 10));

      final underWay = service.reinitialize();
      await firstAtStore.future.timeout(const Duration(seconds: 10));
      final replaced = service.reinitialize();
      final newest = service.reinitialize();
      heldOpen.complete();

      await Future.wait([
        underWay,
        replaced,
        newest,
      ]).timeout(const Duration(seconds: 10));
      expect(reopens, 2, reason: 'the replaced reload must not open the store');
      expect(service.initError, isNull);
      expect(service.initializedLanguage, testLang);
    },
  );

  test('a reload that fails while a newer one waits neither ends init nor '
      'leaves its error', () async {
    // Init belongs to the newest reload: an older one's failure must not
    // release readers onto a store the newer one has still to load.
    final failure = Exception('open failed');
    final atStore = StreamController<Completer<void>>();
    final held = StreamQueue(atStore.stream);
    final (service, _, _) = await loggedInService(
      reopen: () {
        final gate = Completer<void>();
        atStore.add(gate);
        return gate.future;
      },
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));

    final older = service.reinitialize();
    final reader = service.initCompleter.future;
    final olderOpen = await held.next.timeout(const Duration(seconds: 10));
    final newer = service.reinitialize();
    olderOpen.completeError(failure);

    await expectLater(older, throwsA(same(failure)));
    final newerOpen = await held.next.timeout(const Duration(seconds: 10));
    expect(service.isInitializing, isTrue);
    expect(service.initError, isNull);
    newerOpen.complete();

    await newer.timeout(const Duration(seconds: 10));
    await reader.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('a reader of the older reload was never released'),
    );
    expect(service.initError, isNull);
    expect(service.initializedLanguage, testLang);
  });

  for (final (start, storedRoomId) in [
    // A new learner's room is made in their first session, so the store has no
    // room id on the next start.
    ('the first start after the analytics room is made', null),
    ('the first start in a second language', '!other:fakeServer.notExisting'),
  ]) {
    test('$start keeps the words that have not uploaded', () async {
      // The store is rebuilt from the server then, which doesn't have them yet.
      final (service, _, db) = await loggedInService(
        seed: (client, db) async {
          client.rooms.add(ownAnalyticsRoom(client));
          if (storedRoomId != null) {
            await db.updateAnalyticsRoomId(storedRoomId);
          }
          await db.updateLocalAnalytics([
            use(lemma: 'casa', ts: at(0)),
          ], testLang);
        },
      );
      await service.initCompleter.future.timeout(const Duration(seconds: 10));

      expect(service.initError, isNull);
      expect((await service.getLocalUses(testLang)).map((use) => use.lemma), [
        'casa',
      ]);
      expect(
        (await db.getDerivedStats(testLang)).totalXP,
        ConstructUseTypeEnum.corPA.pointValue,
        reason: 'and they still count toward the XP total',
      );
    });
  }

  test('a start on another account keeps none of the words that have not '
      'uploaded', () async {
    final (service, _, _) = await loggedInService(
      seed: (client, db) async {
        client.rooms.add(ownAnalyticsRoom(client));
        await db.updateUserID('@someone-else:fakeServer.notExisting');
        await db.updateLocalAnalytics([
          use(lemma: 'casa', ts: at(0)),
        ], testLang);
      },
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));

    expect(service.initError, isNull);
    expect(await service.getLocalUses(testLang), isEmpty);
  });

  // client#10088
  test('goal records raise XP and level with no cap, each once, and count as '
      'no word', () async {
    final (service, api, db) = await loggedInService(
      seed: (client, db) async => client.rooms.add(ownAnalyticsRoom(client)),
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));
    GoalRecord record(int goal, {DateTime? seenAt}) => GoalRecord(
      roomId: '!session:fakeServer.notExisting',
      goalId: 'slug-$goal',
      seenAt: seenAt ?? at(goal),
      xp: 150,
    );
    final levels = <int>[];
    final levelLanguages = <String>[];
    service.updateDispatcher.levelUpdateStream.stream.listen((update) {
      levels.add(update.newLevel);
      levelLanguages.add(update.language);
    });
    final records = [for (var goal = 1; goal <= 8; goal++) record(goal)];
    final level = DerivedAnalyticsDataModel.calculateLevelWithXp(8 * 150);

    expect(
      await service.updateService.addGoalRecords(records, testLang),
      isTrue,
    );
    // Held already, whenever they are seen again.
    expect(
      await service.updateService.addGoalRecords([
        record(1, seenAt: at(60)),
      ], testLang),
      isTrue,
    );
    await pumpEventQueue();
    var stats = await service.derivedData(testLang);
    expect(stats.totalXP, 8 * 150);
    expect(stats.level, level);
    expect(level, greaterThan(1));
    expect(levels, [level]);
    expect(levelLanguages, [
      testLang,
    ], reason: 'the level badge celebrates only its own language (#10398)');
    expect(
      (api.puts.last['analytics'] as Map)[testLang]['level'],
      level,
      reason: 'the level classmates see',
    );

    // What the upload sends comes back in the learner's events, beside the
    // device's own copy, with one a second device wrote later.
    final pending = await service.getLocalUseBatches(testLang);
    final events = await ServerEventFactory.create();
    addTearDown(events.dispose);
    await service.updateServerAnalytics([
      events.event(pending.values.single, ts: at(100)),
      events.event([record(1, seenAt: at(90))], ts: at(101)),
    ], testLang);
    stats = await service.derivedData(testLang);
    expect(stats.totalXP, 8 * 150);
    await service.clearLocalAnalytics(testLang, pending.keys);
    stats = await service.derivedData(testLang);
    expect(stats.totalXP, 8 * 150);
    final held = await service.getGoalRecords(testLang);
    expect(held, hasLength(8));
    expect(held.firstWhere((r) => r.goalId == 'slug-1').timeStamp, at(1));

    expect(await service.getUses(testLang), isEmpty);
    expect(await db.getUses(testLang), isEmpty);
    expect(await db.getAggregateIds(ConstructTypeEnum.vocab, testLang), []);
    expect(service.numConstructs(ConstructTypeEnum.vocab), 0);
  });

  group('uses in a language that is not the selected one (#10173)', () {
    test('leave the sidebar counts alone', () async {
      final (service, _, db) = await loggedInService(
        seed: (client, db) async {
          await db.updateLocalAnalytics([
            use(lemma: 'casa', ts: at(0)),
          ], testLang);
        },
      );
      await service.initCompleter.future.timeout(const Duration(seconds: 10));
      expect(service.numConstructs(ConstructTypeEnum.vocab), 1);

      await service.updateLocalAnalytics(
        AnalyticsUpdate([
          use(lemma: 'house', ts: at(1)),
          use(lemma: 'dog', ts: at(2)),
        ]),
        'en',
      );

      expect(service.numConstructs(ConstructTypeEnum.vocab), 1);
      expect(
        (await db.getAggregateIds(ConstructTypeEnum.vocab, 'en')).length,
        2,
        reason: 'the English uses are still stored under English',
      );
    });

    // A call credits the language its speaker used, so a level can be gained
    // in a language the learner is not studying. The event says which, so the
    // level badge can leave it alone.
    test('name their own language when they gain a level (#10398)', () async {
      final (service, _, _) = await loggedInService();
      await service.initCompleter.future.timeout(const Duration(seconds: 10));

      final events = await service.updateLocalAnalytics(
        AnalyticsUpdate([use(lemma: 'house', xp: 50, ts: at(1))]),
        'en',
      );

      final levelUp = events.whereType<LevelUpEvent>().single;
      expect(levelUp.language, 'en');
      expect(levelUp.language, isNot(testLang));
    });

    test('earn XP for a spelling that is not the canonical one', () async {
      final (service, _, db) = await loggedInService();
      await service.initCompleter.future.timeout(const Duration(seconds: 10));
      // Both spellings stored; the later one is canonical in a table seeded
      // from storage, so the new use below is of the other.
      await db.updateLocalAnalytics([
        use(lemma: 'hello', ts: at(0)),
        use(lemma: 'Hello', ts: at(1)),
      ], 'en');

      final events = await service.updateLocalAnalytics(
        AnalyticsUpdate([use(lemma: 'hello', ts: at(2))]),
        'en',
      );

      final gained = events.whereType<XPGainedEvent>().single;
      expect(gained.points, ConstructUseTypeEnum.corPA.pointValue);
    });
  });

  group('a word spelled two ways earns XP once over both spellings', () {
    // "hola" at 60 XP and "Hola" at 10: one word at 70. A new use of either
    // spelling earns its own XP and nothing more. Both spellings are used in
    // turn, so at least one update is of the spelling that is not canonical,
    // whichever the table picked when it was seeded.
    final stored = [
      use(lemma: 'hola', xp: 60, ts: at(0)),
      use(lemma: 'Hola', xp: 10, ts: at(1)),
    ];
    const gain = 5;

    Future<void> expectEachUseEarnsOnlyItsOwn(
      AnalyticsDataService service,
      String language,
    ) async {
      for (final (i, spelling) in ['hola', 'Hola', 'hola'].indexed) {
        final events = await service.updateLocalAnalytics(
          AnalyticsUpdate([use(lemma: spelling, xp: gain, ts: at(10 + i))]),
          language,
        );
        expect(
          events.whereType<XPGainedEvent>().single.points,
          gain,
          reason: 'use ${i + 1}, "$spelling"',
        );
      }
    }

    Future<int> earned(
      AnalyticsDataService service,
      String language,
      List<String> spellings,
    ) async {
      final events = await service.updateLocalAnalytics(
        AnalyticsUpdate([
          for (final (i, spelling) in spellings.indexed)
            use(lemma: spelling, xp: gain, ts: at(20 + i)),
        ]),
        language,
      );
      return events.whereType<XPGainedEvent>().single.points;
    }

    for (final (where, selected) in [
      ('in the selected language', true),
      ('in another language', false),
    ]) {
      final language = selected ? testLang : 'en';

      Future<(AnalyticsDataService, AnalyticsDatabase)> start(
        List<OneConstructUse> history,
      ) async {
        final (service, _, db) = await loggedInService(
          seed: selected
              ? (client, db) => db.updateLocalAnalytics(history, language)
              : null,
        );
        await service.initCompleter.future.timeout(const Duration(seconds: 10));
        if (!selected) await db.updateLocalAnalytics(history, language);
        return (service, db);
      }

      test('$where, with unequal histories', () async {
        final (service, _) = await start(stored);
        await expectEachUseEarnsOnlyItsOwn(service, language);
      });

      test(
        '$where, a new spelling of a word at its cap earns nothing',
        () async {
          final (service, _) = await start([
            use(lemma: 'hola', xp: 100, ts: at(0)),
          ]);
          expect(await earned(service, language, ['Hola']), 0);
        },
      );

      test('$where, two spellings in one update each earn once', () async {
        final (service, _) = await start([]);
        expect(await earned(service, language, ['hola', 'Hola']), 2 * gain);
      });
    }
  });

  test('a new word written two ways in one message is one new word', () async {
    final (service, _, _) = await loggedInService();
    await service.initCompleter.future.timeout(const Duration(seconds: 10));
    final sent = [
      use(lemma: 'hola', xp: 5, ts: at(0)),
      use(lemma: 'Hola', xp: 3, ts: at(1)),
      use(lemma: 'perro', ts: at(2)),
    ];
    await service.updateLocalAnalytics(AnalyticsUpdate(sent), testLang);

    expect(
      await service.getNewConstructCount(
        sent,
        ConstructTypeEnum.vocab,
        testLang,
      ),
      2,
    );
  });

  test('a blocked spelling does not stop the word\'s other spelling earning, '
      'in either order', () async {
    final blocked = use(lemma: 'casa', ts: at(0)).identifier;
    final (service, _, _) = await loggedInService(
      seed: (client, db) async {
        final room = ownAnalyticsRoom(client);
        room.setState(
          Event(
            type: PangeaEventTypes.analyticsSettings,
            stateKey: '',
            content: AnalyticsSettingsModel(
              blockedConstructs: {blocked},
            ).toJson(),
            eventId: '\$settings',
            senderId: client.userID!,
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
        client.rooms.add(room);
      },
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));
    expect(service.blockedConstructs, {blocked}, reason: 'precondition');

    for (final (i, order) in [
      ['Casa', 'casa'],
      ['casa', 'Casa'],
    ].indexed) {
      final events = await service.updateLocalAnalytics(
        AnalyticsUpdate([
          for (final (j, lemma) in order.indexed)
            use(lemma: lemma, ts: at(10 * i + j)),
        ]),
        testLang,
      );
      expect(
        events.whereType<XPGainedEvent>().single.points,
        ConstructUseTypeEnum.corPA.pointValue,
        reason: 'order $order',
      );
    }
  });

  test('clearing another language\'s sent batches leaves its total and level '
      'alone', () async {
    // The merge table and blocked constructs a recompute folds over are the
    // L2's, so recomputing another language's total after a flush sent its
    // batches would store and publish a level built from the wrong state.
    final (service, api, db) = await loggedInService();
    await service.initCompleter.future.timeout(const Duration(seconds: 10));
    await db.updateLocalAnalytics([use(lemma: 'deux', ts: at(0))], 'fr');
    await db.updateTotalXP(500, 'fr');
    final batches = await service.getLocalUseBatches('fr');
    final publishedBefore = api.puts.length;

    await service.clearLocalAnalytics('fr', batches.keys);

    expect(await service.getLocalUseBatches('fr'), isEmpty);
    expect((await db.getDerivedStats('fr')).totalXP, 500);
    expect(api.puts, hasLength(publishedBefore));
  });

  test(
    'a server-analytics update completes while init is still in flight',
    () async {
      final service = await serviceMidInit();
      expect(
        service.isInitializing,
        isTrue,
        reason: 'the test must reach the state the init path actually runs in',
      );

      // bulkUpdate lands here from inside _initAnalytics whenever the analytics
      // room holds events the local store does not — the ordinary returning-user
      // and multi-device case, and every language switch. If anything it calls
      // waits on initCompleter, this never returns.
      await service
          .updateServerAnalytics([], testLang)
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => fail(
              'updateServerAnalytics hung: something on the init path is '
              'waiting for init to finish',
            ),
          );

      expect(service.isInitializing, isTrue);
    },
  );

  test('the recomputed level is published without waiting for init', () async {
    final service = await serviceMidInit();

    // Same call, with a language whose stored total is non-zero, so the level
    // publication actually runs rather than short-circuiting on empty data.
    await service.updateXPOffset(600, testLang);
    await service
        .updateServerAnalytics([], testLang)
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('level publication hung on the init path'),
        );

    expect(service.isInitializing, isTrue);
  });

  test('a send that lands after dispose is dropped, not thrown', () async {
    // Logging out while init is in flight: dispose closes the dispatcher's
    // streams and the store, and init's `finally` still sends. That send was
    // an error-level report whose `isLoggedIn` datum read the analytics
    // client, which dispose had just nulled -- so the report itself threw
    // (#8780).
    final service = await serviceMidInit();
    await service.dispose();

    expect(service.isLogged, isFalse);
    expect(service.updateDispatcher.sendEmptyAnalyticsUpdate, returnsNormally);
    expect(
      () => service.updateDispatcher.sendActivityAnalyticsUpdate(null),
      returnsNormally,
    );
  });

  // #10085: a reload opens a new store, and the one it replaces stayed open.
  // On web that connection blocked the store's deletion at sign-out forever.
  test('a reload closes the store it replaces, and a read left on it is '
      'not reported', () async {
    final replacement = await freshDatabase(name: 'analytics_reload_new');
    final (service, _, replaced) = await loggedInService(
      reopenedStore: replacement,
    );
    await service.initCompleter.future.timeout(const Duration(seconds: 10));

    await service.reinitialize().timeout(const Duration(seconds: 10));

    expect(replaced.isClosed, isTrue);
    expect(replacement.isClosed, isFalse);
    final error = await replaced.getLocalUseLanguages().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    expect(
      error,
      isA<AnalyticsDatabaseClosedException>().having(
        (e) => e.closedByReload,
        'closedByReload',
        isTrue,
      ),
    );
    expect(ErrorHandler.shouldReport(error), isFalse);
  });

  // client#10367, client#10364
  group('history load', () {
    const eventCount = 1250;
    late List<Map<String, dynamic>> history;

    setUp(() => history = _serverHistory(eventCount));

    Future<void> seedRoom(Client client, AnalyticsDatabase db) async {
      client.rooms.add(ownAnalyticsRoom(client));
      await db.updateAnalyticsRoomId(ownAnalyticsRoom(client).id);
    }

    /// What a device shows of the history: the XP total, and the uses that
    /// count toward it.
    Future<(int, List<DateTime>, int)> shown(
      AnalyticsDataService service,
      AnalyticsDatabase db,
    ) async => (
      (await db.getDerivedStats(testLang)).totalXP,
      [for (final use in await service.getUses(testLang)) use.timeStamp],
      service.numConstructs(ConstructTypeEnum.vocab),
    );

    /// A device that read all of [history] with nothing in its way.
    Future<(int, List<DateTime>, int)> shownByACleanLoad() async {
      final (service, api, db) = await loggedInService(seed: seedRoom);
      api.history = history;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));
      return shown(service, db);
    }

    test('a new device loads a history longer than 1,000 events in full, '
        'and counts a word\'s XP limit from its first use', () async {
      final (service, api, db) = await loggedInService(seed: seedRoom);
      api.history = history;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(await service.isHistoryComplete(testLang), isTrue);
      final (totalXP, uses, words) = await shown(service, db);
      final perUse = ConstructUseTypeEnum.corPA.pointValue;
      expect(
        totalXP,
        kXpForFlower + (eventCount - 31) * perUse,
        reason: 'casa is capped, every other word is used once',
      );
      expect(words, eventCount - 31, reason: 'two casings are one word');
      expect(uses, contains(at(0)), reason: 'the oldest use is held');
      expect(
        uses,
        isNot(contains(at(eventCount - 1))),
        reason: 'casa passed its limit long before its newest use',
      );
    });

    test('a load that stops partway is not complete, and the next start '
        'reads the rest from where it stopped', () async {
      final (service, api, db) = await loggedInService(seed: seedRoom);
      api.history = history;
      api.refusedHistoryRead = 5;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNotNull);
      expect(await service.isHistoryComplete(testLang), isFalse);
      expect((await db.getHistoryLoad(testLang))?.resumeFrom, '1000');

      api.historyReadsFrom.clear();
      api.refusedHistoryRead = null;
      await service.reinitialize().timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(await service.isHistoryComplete(testLang), isTrue);
      expect(api.historyReadsFrom.first, '1000');
      final (totalXP, uses, words) = await shown(service, db);
      final (cleanXP, cleanUses, cleanWords) = await shownByACleanLoad();
      expect(totalXP, cleanXP);
      expect(uses, cleanUses);
      expect(words, cleanWords);
    });

    test('a resume the server rate-limits keeps its place', () async {
      final (service, api, db) = await loggedInService(
        seed: (client, db) async {
          await seedRoom(client, db);
          await db.saveHistoryLoad(
            testLang,
            const AnalyticsHistoryLoad(
              complete: false,
              predatesRecord: false,
              resumeFrom: '500',
            ),
          );
        },
      );
      api.history = history;
      api.refusedHistoryRead = 1;
      api.refusalCode = 'M_LIMIT_EXCEEDED';
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNotNull);
      expect(api.historyReadsFrom, ['500']);
      expect((await db.getHistoryLoad(testLang))?.resumeFrom, '500');
    });

    test('a device that held only the newest 1,000 events gets the older '
        'ones, and its per-word totals are rebuilt', () async {
      final events = await ServerEventFactory.create();
      addTearDown(events.dispose);
      final (service, api, db) = await loggedInService(
        seed: (client, db) async {
          await seedRoom(client, db);
          // As the limit left it: the newest 1,000, and no record of the load.
          await db.updateServerAnalytics([
            for (final event in history.take(1000))
              events.event(
                ConstructAnalyticsModel.fromJson(
                  event['content'] as Map<String, dynamic>,
                ).uses,
                ts: DateTime.fromMillisecondsSinceEpoch(
                  event['origin_server_ts'] as int,
                ),
                eventId: event['event_id'] as String,
              ),
          ], testLang);
          await db.updateLocalAnalytics([
            use(lemma: 'gato', ts: at(eventCount)),
          ], testLang);
        },
      );
      api.history = history;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(await service.isHistoryComplete(testLang), isTrue);
      expect((await service.getLocalUses(testLang)).map((use) => use.lemma), [
        'gato',
      ]);
      final (totalXP, uses, words) = await shown(service, db);
      final (cleanXP, cleanUses, cleanWords) = await shownByACleanLoad();
      expect(totalXP, cleanXP + ConstructUseTypeEnum.corPA.pointValue);
      expect(uses.where((ts) => ts != at(eventCount)), cleanUses);
      expect(words, cleanWords + 1);
    });

    test('a device in use whose load stops partway keeps a word\'s XP limit '
        'on the pages it stored', () async {
      // casa passes its limit inside the second page from the newest.
      history = _serverHistory(750, repeatedFrom: 300);
      final events = await ServerEventFactory.create();
      addTearDown(events.dispose);
      final (service, api, db) = await loggedInService(
        seed: (client, db) async {
          await seedRoom(client, db);
          await db.updateServerAnalytics([
            for (final event in history.take(250))
              events.event(
                ConstructAnalyticsModel.fromJson(
                  event['content'] as Map<String, dynamic>,
                ).uses,
                ts: DateTime.fromMillisecondsSinceEpoch(
                  event['origin_server_ts'] as int,
                ),
                eventId: event['event_id'] as String,
              ),
          ], testLang);
        },
      );
      api.history = history;
      api.refusedHistoryRead = 3;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(await service.isHistoryComplete(testLang), isFalse);
      final (totalXP, _, words) = await shown(service, db);
      expect(
        totalXP,
        kXpForFlower + (500 - 31) * ConstructUseTypeEnum.corPA.pointValue,
      );
      expect(words, 500 - 31);
    });

    test('a device in use whose check of its history fails keeps what it '
        'has, and the history is not taken as complete', () async {
      final events = await ServerEventFactory.create();
      addTearDown(events.dispose);
      final (service, api, db) = await loggedInService(
        seed: (client, db) async {
          await seedRoom(client, db);
          await db.updateServerAnalytics([
            events.event(usesFor('casa', count: 1), ts: at(0)),
          ], testLang);
        },
      );
      api.history = history;
      api.refusedHistoryRead = 1;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(await service.isHistoryComplete(testLang), isFalse);
      expect((await service.getUses(testLang)).map((use) => use.lemma), [
        'casa',
      ]);
    });

    test('a place to read on from that the server no longer takes starts the '
        'read again from the newest event', () async {
      final (service, api, db) = await loggedInService(
        seed: (client, db) async {
          await seedRoom(client, db);
          await db.saveHistoryLoad(
            testLang,
            const AnalyticsHistoryLoad(
              complete: false,
              predatesRecord: false,
              resumeFrom: 'expired',
            ),
          );
        },
      );
      api.history = history;
      await service.initCompleter.future.timeout(const Duration(seconds: 30));

      expect(service.initError, isNull);
      expect(api.historyReadsFrom.take(2), ['expired', null]);
      expect(await service.isHistoryComplete(testLang), isTrue);
      expect(await service.getUses(testLang), isNotEmpty);
    });

    // client#10394
    group('uploads that arrive by sync', () {
      /// A construct event of one use of [lemma], as the server holds it.
      Map<String, dynamic> upload(String lemma, int minute) => {
        'type': PangeaEventTypes.construct,
        'event_id': '\$live$minute',
        'sender': testUserId,
        'origin_server_ts': at(minute).millisecondsSinceEpoch,
        'content': ConstructAnalyticsModel(
          uses: [use(lemma: lemma, ts: at(minute))],
        ).toJson(),
      };

      /// [event] reaching [client] in a sync of the analytics room for
      /// [lang].
      void sync(
        Client client,
        Map<String, dynamic> event, {
        String lang = testLang,
      }) => client.onSync.add(
        SyncUpdate(
          nextBatch: 'live',
          rooms: RoomsUpdate(
            join: {
              ownAnalyticsRoom(client, lang: lang).id: JoinedRoomUpdate(
                timeline: TimelineUpdate(events: [MatrixEvent.fromJson(event)]),
              ),
            },
          ),
        ),
      );

      Future<Set<String>> storedLemmas(AnalyticsDatabase db) async => {
        for (final use in await db.getUses(testLang)) use.lemma,
      };

      test('one that arrives while the history is read is kept', () async {
        history = _serverHistory(300);
        late Client client;
        final (service, api, db) = await loggedInService(
          seed: (c, db) async {
            client = c;
            await seedRoom(c, db);
          },
        );
        api.history = history;
        // After the server answered with its newest events, so no page has it.
        api.onHistoryRead = (read) {
          if (read == 1) sync(client, upload('nueva', 400));
        };
        await service.initCompleter.future.timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(await storedLemmas(db), contains('nueva'));
        expect((await db.getLastEventTimestamp(testLang))?.toUtc(), at(400));
      });

      test(
        'one for another language, after the learner switches to it '
        'during the read, is not filed under the language being read',
        () async {
          history = _serverHistory(300);
          late Client client;
          final (service, api, db) = await loggedInService(
            seed: (c, db) async {
              client = c;
              await seedRoom(c, db);
            },
          );
          api.history = history;
          api.onHistoryRead = (read) {
            if (read != 1) return;
            client.rooms.add(ownAnalyticsRoom(client, lang: 'en'));
            client.accountData[UserConstants.userProfile] = BasicEvent(
              type: UserConstants.userProfile,
              content: pangea.Profile(
                userSettings: pangea.UserSettings(
                  sourceLanguage: 'es',
                  targetLanguage: 'en',
                ),
              ).toJson(),
            );
            // Dropping the cached profile makes the app read the new one.
            MatrixState.pangeaController.userController.clear();
            sync(client, upload('house', 400), lang: 'en');
            sync(client, upload('nueva', 401));
          };
          await service.initCompleter.future.timeout(
            const Duration(seconds: 30),
          );

          expect(
            MatrixState.pangeaController.userController.userL2?.langCode,
            'en',
            reason: 'the switch reached the app',
          );
          final stored = await storedLemmas(db);
          expect(stored, isNot(contains('house')));
          expect(stored, contains('nueva'));
        },
      );

      test('a new device whose load fails keeps none, and the next start '
          'reads it from the room', () async {
        history = _serverHistory(300);
        final live = upload('nueva', 400);
        late Client client;
        final (service, api, db) = await loggedInService(
          seed: (c, db) async {
            client = c;
            await seedRoom(c, db);
          },
        );
        api.history = history;
        api.refusedHistoryRead = 2;
        api.onHistoryRead = (read) {
          if (read == 1) sync(client, live);
        };
        await service.initCompleter.future.timeout(const Duration(seconds: 30));

        expect(service.initError, isNotNull);
        // An event that arrives after the failure is not stored either.
        sync(client, upload('otra', 401));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await storedLemmas(db), isNot(contains('nueva')));
        expect(await storedLemmas(db), isNot(contains('otra')));
        expect((await db.getLastEventTimestamp(testLang))?.toUtc(), at(299));

        api.history = [live, ...history];
        api.refusedHistoryRead = null;
        api.onHistoryRead = null;
        await service.reinitialize().timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(await service.isHistoryComplete(testLang), isTrue);
        expect(await storedLemmas(db), contains('nueva'));
      });

      test('one held while the read of newer events fails is kept, and the '
          'next start still gets what that read missed', () async {
        // The store holds the oldest 10; the room holds 300 more.
        history = _serverHistory(310);
        final events = await ServerEventFactory.create();
        addTearDown(events.dispose);
        late Client client;
        final (service, api, db) = await loggedInService(
          seed: (c, db) async {
            client = c;
            await seedRoom(c, db);
            await db.updateServerAnalytics(
              [
                for (final event in history.reversed.take(10))
                  events.event(
                    ConstructAnalyticsModel.fromJson(
                      event['content'] as Map<String, dynamic>,
                    ).uses,
                    ts: DateTime.fromMillisecondsSinceEpoch(
                      event['origin_server_ts'] as int,
                    ),
                    eventId: event['event_id'] as String,
                  ),
              ],
              testLang,
              historyLoad: const AnalyticsHistoryLoad.finished(),
            );
          },
        );
        final live = upload('nueva', 400);
        api.history = history;
        api.refusedHistoryRead = 1;
        api.onHistoryRead = (read) {
          if (read == 1) sync(client, live);
        };
        await service.initCompleter.future.timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(await storedLemmas(db), contains('nueva'));
        expect(
          (await db.getHistoryLoad(testLang))?.newerOwedSince?.toUtc(),
          at(9),
        );

        api.history = [live, ...history];
        api.refusedHistoryRead = null;
        api.onHistoryRead = null;
        await service.reinitialize().timeout(const Duration(seconds: 30));

        expect(await db.getUses(testLang), hasLength(311));
        expect((await db.getHistoryLoad(testLang))?.newerOwedSince, isNull);
      });

      test('a failed read of newer events on a store with no events yet is '
          'made good from the start of the room', () async {
        history = _serverHistory(300);
        late Client client;
        final (service, api, db) = await loggedInService(
          seed: (c, db) async {
            client = c;
            await seedRoom(c, db);
            await db.saveHistoryLoad(
              testLang,
              const AnalyticsHistoryLoad.finished(),
            );
          },
        );
        api.history = history;
        api.refusedHistoryRead = 1;
        await service.initCompleter.future.timeout(const Duration(seconds: 30));
        expect(service.initError, isNull);

        sync(client, upload('nueva', 400));
        for (var i = 0; i < 100; i++) {
          if ((await storedLemmas(db)).contains('nueva')) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        api.refusedHistoryRead = null;
        await service.reinitialize().timeout(const Duration(seconds: 30));

        expect(await db.getUses(testLang), hasLength(301));
      });

      test('after a failed read of newer events, the next start still gets '
          'the ones that read missed', () async {
        // The store holds the oldest 10. Another device then sent 300, more
        // than one page, and one more that reaches this device by sync.
        history = _serverHistory(311);
        final events = await ServerEventFactory.create();
        addTearDown(events.dispose);
        late Client client;
        final (service, api, db) = await loggedInService(
          seed: (c, db) async {
            client = c;
            await seedRoom(c, db);
            await db.updateServerAnalytics(
              [
                for (final event in history.reversed.take(10))
                  events.event(
                    ConstructAnalyticsModel.fromJson(
                      event['content'] as Map<String, dynamic>,
                    ).uses,
                    ts: DateTime.fromMillisecondsSinceEpoch(
                      event['origin_server_ts'] as int,
                    ),
                    eventId: event['event_id'] as String,
                  ),
              ],
              testLang,
              historyLoad: const AnalyticsHistoryLoad.finished(),
            );
          },
        );
        api.history = history.skip(1).toList();
        api.refusedHistoryRead = 1;
        await service.initCompleter.future.timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(
          (await db.getHistoryLoad(testLang))?.newerOwedSince?.toUtc(),
          at(9),
        );

        sync(client, history.first);
        for (var i = 0; i < 100; i++) {
          if ((await db.getLastEventTimestamp(testLang))?.toUtc() == at(310)) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect((await db.getLastEventTimestamp(testLang))?.toUtc(), at(310));

        api.history = history;
        api.refusedHistoryRead = null;
        await service.reinitialize().timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(await db.getUses(testLang), hasLength(311));
        expect((await db.getHistoryLoad(testLang))?.newerOwedSince, isNull);
      });
    });

    test(
      'a learner with no analytics room has no history to wait for',
      () async {
        final (service, _, _) = await loggedInService();
        await service.initCompleter.future.timeout(const Duration(seconds: 30));

        expect(service.initError, isNull);
        expect(await service.isHistoryComplete(testLang), isTrue);
      },
    );
  });
}
