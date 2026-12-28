import 'dart:async';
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

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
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
  late Client client;

  /// The read, counted from 1, whose answer is the first one translated; null
  /// for a server that does not send the flag.
  late int? translatedFrom;

  /// How many activities the server lists. With more than one, each read from
  /// [translatedFrom] on finds one more translated, but never the last
  /// [neverTranslated].
  late int activityCount;
  late int neverTranslated;

  /// The read, counted from 1, whose answer is the first with the Can-Do
  /// translated; null for a server that does not send its flag.
  late int? canDoTranslatedFrom;

  /// Reads, counted from 1, the server refuses with this `Retry-After`.
  late Map<int, int> refused;

  /// Reads, counted from 1, the server takes this long to answer.
  late Map<int, Duration> slow;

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
    translatedFrom = 2;
    activityCount = 1;
    neverTranslated = 0;
    canDoTranslatedFrom = null;
    refused = {};
    slow = {};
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
    if (slow[read] case final wait?) await Future<void>.delayed(wait);
    final from = translatedFrom;
    final translatedCount = from == null
        ? 0
        : (read - from + 1).clamp(0, activityCount - neverTranslated);
    bool isDone(int index) => index < translatedCount;
    Map<String, Object> text(int index) => {
      'activity_id': 'a${index + 1}',
      'title': isDone(index) ? translated : original,
      'l2': 'de',
      'coordinates': [0.5, 0.5],
    };
    Map<String, Object> flag(int index) => {
      if (from != null) 'translation_pending': !isDone(index),
    };
    if (isMap) {
      return json([
        for (var i = 0; i < activityCount; i++) {...text(i), ...flag(i)},
      ]);
    }
    return json({
      'missions': [
        {
          'lo_id': 'lo1',
          'objective':
              canDoTranslatedFrom == null || read >= canDoTranslatedFrom!
              ? 'Can order.'
              : 'Puede pedir.',
          if (canDoTranslatedFrom case final from?)
            'translation_pending': read < from,
        },
      ],
      'activities': [
        for (var i = 0; i < activityCount; i++)
          {
            'plan': {
              ...text(i),
              'user_id': '@teacher:test',
              'roles': [
                {'role_id': 'r1', 'name': 'r1'},
              ],
            },
            'version_id': 'v1',
            'learning_objective_refs': ['lo1'],
            ...flag(i),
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

  List<bool> signsOn(WorldMapPinsManager map) => [
    for (final pin in map.filteredPins((_) => true))
      map.isTranslating(pin, null),
  ];

  List<bool> signsOnPage(QuestObjectivesLoader page) => [
    if (page.questLoader.value case AsyncLoaded(value: final outline))
      for (final group in outline.groups)
        for (final activity in group.activities) activity.translating,
  ];

  ActivityPlanModel planTitled(String title) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: '',
      mode: '',
      objective: '',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'es',
      targetLanguage: 'de',
      numberOfParticipants: 2,
    ),
    title: title,
    learningObjective: '',
    instructions: '',
    vocab: const [],
    activityId: 'a1',
  );

  const settle = Duration(seconds: 1);
  const oneInterval = Duration(seconds: 15);
  const longAfter = Duration(minutes: 10);

  void loadWorld(WorldMapPinsManager map, {double north = 1}) =>
      map.loadWorldScopedPins(
        bounds: LatLngBounds(const LatLng(0, 0), LatLng(north, 1)),
        l2: 'de',
        l1: 'es',
      );

  /// Each Can-Do on the page: its statement, and whether it says it is being
  /// translated.
  List<(String, bool)> canDosOnPage(QuestObjectivesLoader page) => [
    if (page.questLoader.value case AsyncLoaded(value: final outline))
      for (final group in outline.groups)
        (group.objective.objective, group.translating),
  ];

  group("the course page's Can-Dos", () {
    setUp(() => translatedFrom = 1);

    test('show the original, saying so, until the translation is in', () {
      canDoTranslatedFrom = 3;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(settle);
        expect(canDosOnPage(page), [('Puede pedir.', true)]);

        async.elapse(oneInterval);
        expect(canDosOnPage(page), [('Puede pedir.', true)]);
        async.elapse(oneInterval);
        expect(canDosOnPage(page), [('Can order.', false)]);

        async.elapse(longAfter);
        expect(activityReads, hasLength(3));
        page.dispose();
      });
    });

    test('stop saying so when the re-reads stop', () {
      canDoTranslatedFrom = 99;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(const Duration(seconds: 100));
        expect(canDosOnPage(page), [('Puede pedir.', true)]);
        async.elapse(const Duration(seconds: 25));
        expect(canDosOnPage(page), [('Puede pedir.', false)]);
        page.dispose();
      });
    });

    test('are asked for without waiting for their translation', () {
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(settle);
        expect(activityReads.single, contains('"defer_translation":true'));
        // A server that sends no flag: nothing is pending.
        expect(canDosOnPage(page), [('Can order.', false)]);
        page.dispose();
      });
    });
  });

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

    test('a card says it is being translated until the translation is in', () {
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(settle);
        expect(signsOn(map), [true]);

        async.elapse(oneInterval);
        expect(titlesOn(map), [translated]);
        expect(signsOn(map), [false]);
      });
    });

    test('a card stops saying so when the re-reads stop after 2 minutes', () {
      translatedFrom = 99;
      onFakeClock((async) {
        late final WorldMapPinsManager map;
        final signsDrawn = <bool>[];
        map = WorldMapPinsManager(
          onPinsReread: () => signsDrawn.addAll(signsOn(map)),
        );
        loadWorld(map);
        async.elapse(const Duration(seconds: 100));
        expect(signsOn(map), [true]);

        async.elapse(const Duration(seconds: 25));
        expect(titlesOn(map), [original]);
        expect(signsOn(map), [false]);
        expect(signsDrawn.last, isFalse);
      });
    });

    test('a full viewport keeps filling in past 2 minutes, for as long as '
        'translations arrive', () {
      activityCount = 12;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(const Duration(seconds: 121));
        expect(signsOn(map).where((sign) => sign), hasLength(4));

        async.elapse(longAfter);
        expect(titlesOn(map), List.filled(12, translated));
        expect(activityReads, hasLength(13));
      });
    });

    test('a card stops saying so when the learner leaves for a course', () {
      translatedFrom = 99;
      slow = {2: const Duration(seconds: 5)};
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(settle);
        map.loadCourseScopedPins('q1');
        expect(titlesOn(map), [original]);
        expect(signsOn(map), [false]);
        map.dispose();
        async.elapse(longAfter);
      });
    });

    test('a card already showing a translated plan does not say so', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        async.elapse(settle);
        final card = map.filteredPins((_) => true).single;
        expect(map.isTranslating(card, planTitled(original)), isTrue);
        expect(map.isTranslating(card, planTitled(translated)), isFalse);
        map.dispose();
      });
    });

    test('a late answer for a viewport moved on from is not read again', () {
      translatedFrom = 99;
      slow = {1: const Duration(seconds: 5)};
      onFakeClock((async) {
        final map = WorldMapPinsManager();
        loadWorld(map);
        loadWorld(map, north: 2);
        async.elapse(settle + oneInterval + oneInterval);
        map.dispose();
      });
      expect(activityReads, hasLength(4));
      expect(activityReads[1], isNot(activityReads[0]));
      expect(activityReads.sublist(2), everyElement(activityReads[1]));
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

    test('a card says it is being translated until the translation is in, and '
        'the in-memory outline never does', () {
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(settle);
        expect(titlesOnPage(page), [original]);
        expect(signsOnPage(page), [true]);
        final kept = QuestRepo.cachedOutline('q1')!.result!;
        expect(kept.groups.single.activities.single.translating, isFalse);

        async.elapse(oneInterval);
        expect(titlesOnPage(page), [translated]);
        expect(signsOnPage(page), [false]);
        page.dispose();
      });
    });

    test('a card stops saying so when the re-reads stop after 2 minutes', () {
      translatedFrom = 99;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(const Duration(seconds: 100));
        expect(signsOnPage(page), [true]);

        async.elapse(const Duration(seconds: 25));
        expect(titlesOnPage(page), [original]);
        expect(signsOnPage(page), [false]);
        page.dispose();
      });
    });

    test('a large course keeps filling in past 2 minutes, for as long as '
        'translations arrive', () {
      activityCount = 12;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        async.elapse(const Duration(seconds: 121));
        expect(signsOnPage(page).where((sign) => sign), hasLength(4));

        async.elapse(longAfter);
        expect(titlesOnPage(page), List.filled(12, translated));
        expect(signsOnPage(page), List.filled(12, false));
        expect(activityReads, hasLength(13));
        page.dispose();
      });
    });

    test('a card whose translation never comes stops saying so 2 minutes after '
        'the last one that did', () {
      activityCount = 3;
      neverTranslated = 1;
      onFakeClock((async) {
        final page = QuestObjectivesLoader(client: client);
        page.loadOutline('q1');
        // The second and last translation arrives at 30 seconds.
        async.elapse(const Duration(seconds: 149));
        expect(signsOnPage(page), [false, false, true]);

        async.elapse(const Duration(seconds: 2));
        expect(titlesOnPage(page), [translated, translated, original]);
        expect(signsOnPage(page), [false, false, false]);

        final reads = activityReads.length;
        async.elapse(longAfter);
        expect(activityReads, hasLength(reads));
        page.dispose();
      });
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

  group('the plan behind a large card', () {
    late List<String> planReads;
    late String planTitle;
    late Completer<void> answer;

    setUp(() {
      ActivityPlanRepo.instance.resetForTesting();
      planReads = [];
      planTitle = original;
      answer = Completer()..complete();
    });
    tearDown(() => ActivityPlanRepo.instance.resetForTesting());

    // Each test has its own activity: the repo reads a plan again only once
    // per session.
    QuestActivityCard listed(String id, String title, {bool pending = false}) =>
        QuestActivityCard(
          activityId: id,
          title: title,
          l2: 'de',
          coordinates: null,
          learningObjectiveRefs: const [],
          translationPending: pending,
        );

    Future<void> onServer(Future<void> Function() body) => http.runWithClient(
      body,
      () {
        return MockClient((request) async {
          final id = (jsonDecode(request.body)['activity_ids'] as List).single;
          planReads.add(id as String);
          final title = planTitle;
          await answer.future;
          return json({
            'activities': {
              id: {
                'plan': {
                  'activity_id': id,
                  'title': title,
                  'user_id': '@teacher:test',
                  'roles': [
                    {'role_id': 'r1', 'name': 'r1'},
                  ],
                },
                'l1': 'en',
                'version_id': 'v1',
              },
            },
            'removed': <String>[],
            'unavailable': <String>[],
          });
        });
      },
    );

    Future<void> landed() =>
        Future<void>.delayed(const Duration(milliseconds: 50));

    /// Draws [card] and waits for whatever that asked for.
    Future<String?> draw(QuestActivityCard card) async {
      final title = WorldMapPinsManager.largeCardPlan(card)?.title;
      await landed();
      return title;
    }

    test('is read again once the listing is translated and it is not', () {
      return onServer(() async {
        await draw(listed('p1', original, pending: true));
        expect(await draw(listed('p1', original, pending: true)), original);
        expect(planReads, hasLength(1));

        planTitle = translated;
        await draw(listed('p1', translated));
        expect(planReads, hasLength(2));
        expect(await draw(listed('p1', translated)), translated);
        expect(planReads, hasLength(2));
      });
    });

    test('is read again when it was still loading as the translation came', () {
      return onServer(() async {
        answer = Completer();
        await draw(listed('p2', original, pending: true));
        expect(await draw(listed('p2', translated)), isNull);
        expect(planReads, hasLength(1));

        planTitle = translated;
        answer.complete();
        await landed();
        expect(await draw(listed('p2', translated)), original);
        expect(planReads, hasLength(2));
        expect(await draw(listed('p2', translated)), translated);
      });
    });

    test('keeps its second read when a 429 drops it before it is sent', () {
      return onServer(() async {
        await draw(listed('p4', original, pending: true));

        WorldMapPinsManager.largeCardPlan(listed('p4', translated));
        ActivityPlanRepo.instance.rateLimitedForTesting();
        await landed();
        expect(planReads, hasLength(1));

        RateLimitPause.choreoReads.reset();
        await draw(listed('p4', translated));
        expect(planReads, hasLength(2));
      });
    });

    test('that never matches is read again only once', () {
      return onServer(() async {
        for (var i = 0; i < 5; i++) {
          await draw(listed('p3', translated));
        }
        expect(planReads, hasLength(2));
      });
    });
  });
}
