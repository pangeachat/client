import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// A joined course in another language than the one the learner is learning
/// now shows the progress last saved for it, read from that language's
/// analytics room, so its page needs no language switch to show progress.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const courseId = '!course:fakeServer.notExisting';

  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: [
          for (final code in ['en', 'es', 'de'])
            {
              'language_code': code,
              'language_name': code,
              'script': 'Latn',
              'l2_support': 'full',
            },
        ],
      }),
    });
    await PLanguageStore.initialize();
  });

  setUp(() async {
    client = await getTestClient();
    // The learner is learning Spanish now.
    MatrixState.pangeaController = FakePangeaController(
      userL2: PLanguageStore.byLangCode('es'),
      client: client,
    );
  });

  tearDown(() async {
    await client.dispose();
  });

  void put(
    Room room,
    String type,
    Map<String, Object?> content, [
    String key = '',
  ]) => room.setState(
    Event(
      type: type,
      content: content,
      stateKey: key,
      senderId: client.userID!,
      eventId: '\$${room.id}_${type}_$key',
      originServerTs: DateTime.utc(2026, 10, 1),
      room: room,
    ),
  );

  /// A joined course whose plan is in [language].
  Room course(String language, {Membership membership = Membership.join}) {
    final room = Room(id: courseId, client: client, membership: membership);
    put(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    put(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-1', l2: language).toJson(),
    );
    client.rooms.add(room);
    return room;
  }

  /// The learner's analytics room for [language], holding [record] for the
  /// course when one is given.
  Room analyticsRoom(String language, {CourseProgressEvent? record}) {
    final room = Room(
      id: '!analytics_$language:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    )..partial = false;
    put(room, EventTypes.RoomCreate, {
      'type': PangeaRoomTypes.analytics,
      ModelKey.langCode: language,
    });
    if (record != null) {
      put(room, PangeaEventTypes.courseProgress, record.toJson(), courseId);
    }
    client.rooms.add(room);
    return room;
  }

  CourseProgressEvent record() => CourseProgressEvent(
    computedAt: DateTime.utc(2026, 12, 1),
    appVersion: '5.0.18',
    xpToComplete: 1000,
    canDos: const {
      'lo-1': CanDoProgress(
        xp: 400,
        breakdown: MissionXpBreakdown(chat: 250, goals: 50, practice: 100),
        completed: false,
        bestXp: 650,
      ),
    },
  );

  Future<QuestObjectivesLoader> load() async {
    final loader = QuestObjectivesLoader(client: client);
    addTearDown(loader.dispose);
    // No quest to fetch: only the course's saved record is under test.
    await loader.loadOutline(null, courseRoomId: courseId);
    await Future<void>.delayed(Duration.zero);
    return loader;
  }

  test('shows what was last saved for each Can-Do, and tells its listeners '
      'when the record is read', () async {
    course('de');
    analyticsRoom('de', record: record());
    final loader = QuestObjectivesLoader(client: client);
    addTearDown(loader.dispose);
    var told = 0;
    loader.questLoader.addListener(() => told++);
    await loader.loadOutline(null, courseRoomId: courseId);
    await Future<void>.delayed(Duration.zero);

    final progress = loader.missionProgress('lo-1');
    expect(progress, isNotNull);
    expect(progress!.xp, 400);
    expect(progress.bestXp, 650);
    expect(progress.threshold, 1000);
    expect(progress.breakdown.practice, 100);
    expect(progress.breakdown.conversation, 300);
    expect(told, greaterThan(0));
  });

  test('the full course plan is told there is progress to show when a '
      'record is saved, and none without one', () async {
    course('de');
    analyticsRoom('de', record: record());
    expect((await load()).hasProgressToShow, isTrue);

    client.rooms.clear();
    course('de');
    analyticsRoom('de');
    expect((await load()).hasProgressToShow, isFalse);
  });

  test('a record that arrives after the page loaded is read, so the page and '
      'the map keep reading the same one', () async {
    course('de');
    final analytics = analyticsRoom('de');
    final loader = await load();
    expect(loader.missionProgress('lo-1'), isNull);

    var told = 0;
    loader.questLoader.addListener(() => told++);
    put(
      analytics,
      PangeaEventTypes.courseProgress,
      record().toJson(),
      courseId,
    );
    client.onRoomState.add((
      roomId: analytics.id,
      state: analytics.getState(PangeaEventTypes.courseProgress, courseId)!,
    ));
    await Future<void>.delayed(Duration.zero);

    expect(loader.missionProgress('lo-1')?.bestXp, 650);
    expect(told, greaterThan(0));
  });

  test('a Can-Do completed in a record saved before best XP was kept stays '
      'complete, though its XP has since fallen', () async {
    course('de');
    analyticsRoom(
      'de',
      record: CourseProgressEvent(
        computedAt: DateTime.utc(2026, 12, 1),
        appVersion: '5.0.1',
        xpToComplete: 30,
        canDos: const {
          'lo-1': CanDoProgress(
            xp: 10,
            breakdown: MissionXpBreakdown(chat: 10),
            completed: true,
          ),
        },
      ),
    );
    final loader = await load();
    expect(loader.missionProgress('lo-1')?.bestXp, 30);
  });

  test('counts the stars kept in that language\'s own record', () async {
    course('de');
    final room = analyticsRoom('de', record: record());
    expect((await load()).missionProgress('lo-1')?.starsEarned, 0);

    put(
      room,
      PangeaEventTypes.canDoStars,
      const CanDoStars({'lo-1': CanDoBest(bestXp: 650, stars: 1)}).toJson(),
    );
    final progress = (await load()).missionProgress('lo-1');
    expect((progress?.starsEarned, progress?.starsAsked), (1, 1));
  });

  test('a Can-Do the record does not carry has no progress to show, never '
      'a false zero', () async {
    course('de');
    analyticsRoom('de', record: record());
    final loader = await load();
    expect(loader.missionProgress('lo-2'), isNull);
  });

  test('with no record saved, or no analytics room for that language yet, '
      'there is nothing to show', () async {
    course('de');
    analyticsRoom('de');
    expect((await load()).missionProgress('lo-1'), isNull);

    client.rooms.removeWhere((room) => room.id.startsWith('!analytics_'));
    expect((await load()).missionProgress('lo-1'), isNull);
  });

  test('a record that cannot be read shows nothing', () async {
    course('de');
    final room = analyticsRoom('de');
    put(room, PangeaEventTypes.courseProgress, {'can_dos': 'nope'}, courseId);
    expect((await load()).missionProgress('lo-1'), isNull);
  });

  test('a course in the language being learned does not read the saved '
      'record: its progress is the live one', () async {
    course('es');
    analyticsRoom('es', record: record());
    expect((await load()).missionProgress('lo-1'), isNull);
  });

  test('a course the learner has not joined shows no saved progress', () async {
    course('de', membership: Membership.invite);
    analyticsRoom('de', record: record());
    expect((await load()).missionProgress('lo-1'), isNull);
  });
}
