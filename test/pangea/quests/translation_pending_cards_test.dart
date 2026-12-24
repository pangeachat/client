import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// Activity cards on the world map and the course page fill in with their
/// translation while the page is open (pangeachat/2-step-choreographer#3104),
/// over the real repos and a server that finishes the translation after a
/// given number of reads.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const original = 'Order a coffee';
  const translated = 'Pedir un café';

  /// The listing and map reads the server got, as `METHOD path?query body`.
  late List<String> activityReads;
  late int questReads;
  late String activityId;
  late Client client;

  /// The read, counted from 1, whose answer is the first one translated; null
  /// for a server that does not send the flag.
  late int? translatedFrom;

  /// Reads, counted from 1, the server refuses with this `Retry-After`.
  late Map<int, int> refused;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('translation_cards');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    await GetStorage.init('activity_plan_storage');
    dotenv.testLoad(
      mergeWith: {
        'CHOREO_API': 'https://api.test.invalid/choreo',
        'CMS_API': 'https://cms.test.invalid',
        'BOT_NAME': 'pangeabot',
      },
    );
    MatrixState.pangeaController = FakePangeaController(accessToken: 'token');
  });

  setUp(() async {
    activityReads = [];
    questReads = 0;
    activityId = 'a1';
    translatedFrom = 2;
    refused = {};
    client = await getTestClient();
    QuestRepo.debugDisplayL1 = 'es';
    // The real read waits on storage, which a fake clock cannot advance.
    QuestRepo.debugQuest = (id) async {
      questReads++;
      return Result.value(
        QuestPlan(
          id: id,
          name: 'Quest',
          description: '',
          targetLanguage: 'de',
          sequence: const [
            QuestObjectiveStep(
              objective: LearningObjective(id: 'lo1', objective: ''),
              wasMinted: false,
            ),
          ],
        ),
      );
    };
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.activityReadPause.reset();
  });

  tearDown(() async {
    RateLimitPause.now = DateTime.now;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.debugQuest = null;
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.activityReadPause.reset();
    await client.dispose();
  });

  http.Response json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> serve(http.Request request) async {
    final path = request.url.path;
    final isMap = path.endsWith('/activities/bbox');
    if (!isMap && !path.endsWith('/quests/q1/activities')) {
      return http.Response('{}', 404);
    }
    activityReads.add('${request.method} ${request.url} ${request.body}');
    final read = activityReads.length;
    if (refused[read] case final retryAfter?) {
      return http.Response('{}', 429, headers: {'retry-after': '$retryAfter'});
    }
    final done = translatedFrom != null && read >= translatedFrom!;
    final text = {
      'activity_id': activityId,
      'title': done ? translated : original,
      'l2': 'de',
      'coordinates': [0.5, 0.5],
    };
    final flag = {if (translatedFrom != null) 'translation_pending': !done};
    if (isMap) {
      return json([
        {...text, ...flag},
      ]);
    }
    return json({
      'missions': [
        {'lo_id': 'lo1', 'objective': 'Can order.'},
      ],
      'activities': [
        {
          'plan': {
            ...text,
            'user_id': '@teacher:test',
            'roles': [
              {'role_id': 'r1', 'name': 'r1'},
            ],
          },
          'version_id': 'v1',
          'learning_objective_refs': ['lo1'],
          ...flag,
        },
      ],
    });
  }

  /// Runs [body] on a fake clock, against the server above.
  void onFakeClock(void Function(FakeAsync async) body) => fakeAsync((async) {
    RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
    http.runWithClient(() => body(async), () => MockClient(serve));
  });

  List<String> titlesOn(WorldMapPinsManager map) => [
    for (final pin in map.filteredPins((_) => true)) pin.title,
  ];

  List<String> titlesOnPage(QuestObjectivesLoader page) => [
    if (page.questLoader.value case AsyncLoaded(value: final outline))
      for (final group in outline.groups)
        for (final activity in group.activities) activity.plan.title,
  ];

  const settle = Duration(seconds: 1);
  const oneInterval = Duration(seconds: 15);
  const longAfter = Duration(minutes: 10);

  Future<void> loadWorld(WorldMapPinsManager map) => map.loadWorldScopedPins(
    bounds: LatLngBounds(const LatLng(0, 0), const LatLng(1, 1)),
    l2: 'de',
    l1: 'es',
  );

  group('the world map', () {
    test('shows a translation once a re-read has it, then stops', () {
      onFakeClock((async) {
        var rereads = 0;
        final map = WorldMapPinsManager(onPinsReread: () => rereads++);
        loadWorld(map);
        async.elapse(settle);
        expect(titlesOn(map), [original]);

        async.elapse(oneInterval);
        expect(titlesOn(map), [translated]);
        expect(rereads, 1);

        async.elapse(longAfter);
        expect(activityReads, hasLength(2));
        expect(activityReads[1], activityReads[0]);
      });
    });

    /// Whether the read that brings the translation also asks for the plan a
    /// large card shows, once that plan is in memory with [planTitle]. That
    /// read is the re-read, or with [byPanning] a camera move before it.
    Future<bool> asksForPlanTitled(
      String planTitle, {
      bool byPanning = false,
    }) async {
      final plans = ActivityPlanRepo.instance;
      addTearDown(plans.resetForTesting);
      plans.resetForTesting();
      await http.runWithClient(
        () => plans.getPlan(activityId, forceRefresh: true),
        () => MockClient(
          (_) async => json({
            'plan': {
              'activity_id': activityId,
              'title': planTitle,
              'user_id': '@teacher:test',
              'roles': [
                {'role_id': 'r1', 'name': 'r1'},
              ],
            },
            'l1': 'en',
            'version_id': 'v1',
          }),
        ),
      );
      expect(plans.cachedPlan(activityId)?.title, planTitle);

      var asked = false;
      onFakeClock((async) {
        final map = WorldMapPinsManager(
          onPinsReread: () => asked = plans.isHydrating(activityId),
        );
        loadWorld(map);
        async.elapse(settle);
        if (byPanning) {
          loadWorld(map).then((_) => asked = plans.isHydrating(activityId));
          async.elapse(settle);
        } else {
          async.elapse(oneInterval);
        }
        expect(titlesOn(map), [translated]);
      });
      return asked;
    }

    test('leaves a plan alone that is already translated', () async {
      expect(await asksForPlanTitled(translated), isFalse);
    });

    test('reads a plan again that is still in the original text', () async {
      expect(await asksForPlanTitled(original), isTrue);
    });

    test('reads it again too when a camera move brings the translation '
        'first', () async {
      // Another activity: the repo reads each one again once per session.
      activityId = 'a2';
      expect(await asksForPlanTitled(original, byPanning: true), isTrue);
    });

    test('a server that does not send the flag is read once', () {
      translatedFrom = null;
      onFakeClock((async) {
        loadWorld(WorldMapPinsManager());
        async.elapse(longAfter);
      });
      expect(activityReads, hasLength(1));
    });

    test('keeps its pins through a 429 and waits out its Retry-After', () {
      refused = {2: 40};
      translatedFrom = 3;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(const Duration(seconds: 50));
        expect(activityReads, hasLength(2));
        expect(titlesOn(map), [original]);

        async.elapse(const Duration(seconds: 10));
        expect(activityReads, hasLength(3));
        expect(titlesOn(map), [translated]);
      });
    });

    test('a map that is gone reads nothing more', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(settle);
        map.dispose();
        async.elapse(longAfter);
      });
      expect(activityReads, hasLength(1));
    });

    test('a map gone before its first answer starts no re-read', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        map.dispose();
        async.elapse(longAfter);
      });
      expect(activityReads, hasLength(1));
    });

    test('opening a course ends the world re-read', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(settle);
        map.loadCourseScopedPins('q1');
        async.elapse(longAfter);
        map.dispose();
      });
      expect(
        activityReads.where((read) => read.startsWith('GET')),
        hasLength(1),
      );
    });
  });

  group('the course page', () {
    test('shows a translation once a re-read has it, and the in-memory outline '
        'is the fresh one', () {
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(settle);
        expect(titlesOnPage(page), [original]);

        async.elapse(oneInterval);
        expect(titlesOnPage(page), [translated]);
        final kept = QuestRepo.cachedOutline('q1')!.result!;
        expect(kept.groups.single.activities.single.plan.title, translated);

        async.elapse(longAfter);
        expect(activityReads, hasLength(2));
        expect(activityReads[1], activityReads[0]);
        expect(questReads, 1);
        page.dispose();
      });
    });

    test('a server that does not send the flag is read once', () {
      translatedFrom = null;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(longAfter);
        page.dispose();
      });
      expect(activityReads, hasLength(1));
    });

    test('a page left reads nothing more', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(settle);
        page.dispose();
        async.elapse(longAfter);
      });
      expect(activityReads, hasLength(1));
    });

    test('a failed re-read keeps the outline in memory', () {
      refused = {2: 300};
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(longAfter);
        expect(activityReads, hasLength(2));
        expect(titlesOnPage(page), [original]);
        expect(QuestRepo.cachedOutline('q1')!.isValue, isTrue);
        page.dispose();
      });
    });

    test('the page and its map share each re-read, and both show it', () {
      translatedFrom = 3;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(const Duration(seconds: 5));
        final map = WorldMapPinsManager();
        map.loadCourseScopedPins('q1');
        async.elapse(const Duration(seconds: 45));
        expect(activityReads, hasLength(3));
        expect(titlesOnPage(page), [translated]);
        expect(titlesOn(map), [translated]);
        page.dispose();
        map.dispose();
      });
    });
  });
}
