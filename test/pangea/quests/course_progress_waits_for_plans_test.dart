import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:package_info_plus/package_info_plus.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/analytics/analytics_constants.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/course_progress_writer.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../analytics_data/analytics_fixtures.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// The course progress check while a session's plan is loading
/// (ADMIN-DASH-API-1W). A session's goals come from its plan, and so does
/// the language of one saved before saves were filed by language; a loaded
/// plan leaves the cache after an hour, so a check in between saw its
/// Missions without that XP and wrote that, and the check after the plan came
/// back wrote it back, every hour the app stayed open.
///
/// And the check between uploads, which records only a Mission newly complete
/// (client#9698).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Before the plan repo is touched (the session's plan getter reaches it):
  // its cache builds a GetStorage container, which asks path_provider at once.
  final tempDir = Directory.systemTemp.createTempSync('progress_plan_wait');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );

  final es = LanguageModel(langCode: 'es', displayName: 'Spanish');
  const userId = '@test:fakeServer.notExisting';
  const questId = 'quest-1';
  const missionId = 'lo-1';
  const activityId = 'activity-1';
  const courseRoomId = '!course:fakeServer.notExisting';
  const sessionId = '!session:fakeServer.notExisting';
  const planKey = '${activityId}_en_v1';
  final savedAt = DateTime.utc(2026, 5, 1, 12);
  // FakeMatrixApi answers state writes for this room only.
  const analyticsRoomId = '!1234:fakeServer.notExisting';

  final cache = MissionXpCache.instance;
  final analytics = _Analytics()..loaded = 'es';
  late Client client;

  /// Takes the session's plan out of the plan cache, as the cache does when
  /// its hour is up.
  void lapsePlan() =>
      unawaited(GetStorage('activity_plan_storage').remove(planKey));

  setUpAll(() async {
    await GetStorage.init('activity_plan_storage');
    PackageInfo.setMockInitialValues(
      appName: 'Pangea Chat',
      packageName: 'com.talktolearn.chat',
      version: '5.0.18',
      buildNumber: '1',
      buildSignature: '',
    );
    MatrixState.pangeaController = _Controller(_Users(es), _Matrix(analytics));
  });

  setUp(() async {
    client = await getTestClient();
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    CanDoMergesRepo.debugReadRows = () async => const [];
    ErrorHandler.resetReportedOnceKeysForTest();
    FakeMatrixApi.calledEndpoints.clear();
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    CanDoMergesRepo.resetForTest();
    QuestRepo.resetOutlineCacheForTest();
    lapsePlan();
    await client.dispose();
  });

  Event stateEvent(
    Room room, {
    required String type,
    required Map<String, dynamic> content,
    String stateKey = '',
    DateTime? at,
  }) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: userId,
    eventId: '\$${type}_$stateKey',
    originServerTs: at ?? DateTime.utc(2026, 10, 1, 12),
    room: room,
  );

  ActivityPlanModel plan() => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: 'food',
      mode: 'Roleplay',
      objective: 'order food',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'es',
      numberOfParticipants: 2,
    ),
    title: 'At the market',
    learningObjective: 'order food',
    instructions: 'i',
    vocab: [Vocab(lemma: 'casa', pos: 'noun')],
    activityId: activityId,
    roles: const {},
  );

  void stubOutline() {
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async => Result.value(
      QuestOutline(
        quest: const QuestPlan(
          id: questId,
          name: 'Quest',
          description: '',
          targetLanguage: 'es',
          sequence: [
            QuestObjectiveStep(
              objective: LearningObjective(id: missionId, objective: 'm'),
              wasMinted: false,
            ),
          ],
        ),
        groups: [
          QuestObjectiveGroup(
            objective: const LearningObjective(id: missionId, objective: 'm'),
            activities: [QuestActivity(activityId: activityId, plan: plan())],
          ),
        ],
      ),
    );
  }

  void registerCourse() {
    final space = Room(
      id: courseRoomId,
      client: client,
      membership: Membership.join,
    );
    space.setState(
      stateEvent(
        space,
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
      ),
    );
    space.setState(
      stateEvent(
        space,
        type: PangeaEventTypes.coursePlan,
        content: CoursePlanEvent(uuid: questId, l2: 'es').toJson(),
      ),
    );
    giveCourseItsList(space, {missionId: []});
    client.rooms.add(space);
  }

  /// A session the learner holds a seat in, [saved] or still running, whose
  /// state holds only a reference to its plan, which loads from the backend.
  /// Its [awardedGoals] were last awarded at [savedAt], when a saved one was
  /// saved. Whether it is filed
  /// under a language is the analytics room's ([analyticsRoomWithRecord]).
  _SessionRoom registerSession({bool saved = true, int awardedGoals = 0}) {
    final room = _SessionRoom(
      id: sessionId,
      client: client,
      membership: Membership.join,
    );
    room.setState(
      stateEvent(
        room,
        type: EventTypes.RoomCreate,
        content: {'type': '${PangeaRoomTypes.activitySession}:$activityId'},
      ),
    );
    room.setState(
      stateEvent(
        room,
        type: PangeaEventTypes.activityPlan,
        content: {
          ActivitySessionConstants.activityId: activityId,
          ActivitySessionConstants.versionId: 'v1',
        },
      ),
    );
    room.setState(
      stateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: userId,
            role: 'Buyer',
            finishedAt: saved ? savedAt : null,
            archivedAt: saved ? savedAt : null,
          ),
        }).toJson(),
      ),
    );
    if (awardedGoals > 0) {
      room.setState(
        stateEvent(
          room,
          type: PangeaEventTypes.orchestratorAwardedGoals,
          content: {
            'awards': {
              'r1': [for (var i = 1; i <= awardedGoals; i++) 'slug-$i'],
            },
          },
          at: savedAt,
        ),
      );
    }
    client.rooms.add(room);
    return room;
  }

  /// Puts the session's plan, with five goals for the learner's role, in the
  /// plan cache as a read from the backend leaves it.
  void storePlan() => unawaited(
    GetStorage('activity_plan_storage').write(planKey, {
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'response': {
        'plan': {
          'activity_id': activityId,
          'title': 'At the market',
          'learning_objective': 'order food',
          'l2': 'es',
          'mode': 'Roleplay',
          'cefr_level': 'A1',
          'roles': [
            {'role_id': 'r1', 'name': 'Buyer'},
          ],
          'goals': [
            for (var i = 1; i <= 5; i++)
              {
                'id': 'g$i',
                'goal': 'goal $i',
                'goal_slug': 'slug-$i',
                'role_ids': ['r1'],
              },
          ],
          'vocab': [
            {'lemma': 'casa', 'pos': 'NOUN'},
          ],
        },
        'l1': 'en',
        'version_id': 'v1',
      },
    }),
  );

  /// The learner's Spanish analytics room, holding the course's record at
  /// [xp] (no record when null), and filing the session under Spanish when
  /// [filesSession].
  Room analyticsRoomWithRecord(int? xp, {bool filesSession = false}) {
    final room = Room(
      id: analyticsRoomId,
      client: client,
      membership: Membership.join,
    );
    room.setState(
      stateEvent(
        room,
        type: EventTypes.RoomCreate,
        content: {'type': PangeaRoomTypes.analytics, ModelKey.langCode: 'es'},
      ),
    );
    if (filesSession) {
      room.setState(
        stateEvent(
          room,
          type: PangeaEventTypes.activityRoomIds,
          content: {
            AnalyticsConstants.roomIds: [sessionId],
          },
        ),
      );
    }
    client.rooms.add(room);
    if (xp == null) return room;
    room.setState(
      stateEvent(
        room,
        type: PangeaEventTypes.courseProgress,
        stateKey: courseRoomId,
        content: CourseProgressEvent(
          computedAt: DateTime.utc(2026, 11, 2, 10, 32),
          appVersion: '5.0.18+1',
          xpToComplete: kDefaultXpToCompleteObjective,
          canDos: {
            missionId: CanDoProgress(
              xp: xp,
              breakdown: MissionXpBreakdown(practice: xp),
              completed: false,
            ),
          },
        ).toJson(),
      ),
    );
    return room;
  }

  /// [sessionXp] earned in the session and 50 practising the Mission's word
  /// outside any session.
  Future<void> readXp({int sessionXp = 300}) async {
    analytics.store['es'] = [
      use(lemma: 'mesa', xp: sessionXp, ts: at(0), roomId: sessionId),
      use(lemma: 'casa', xp: 50, ts: at(1)),
    ];
    cache.ensureWired();
    for (var i = 0; i < 3; i++) {
      await cache.refresh();
      await Future<void>.delayed(Duration.zero);
    }
    expect(cache.hasReadFor('es'), isTrue);
  }

  Iterable<String> progressWrites() => FakeMatrixApi.calledEndpoints.keys.where(
    (path) => path.contains('/state/${PangeaEventTypes.courseProgress}'),
  );

  test('the session waits for its plan, filed or not', () async {
    registerSession();
    expect(client.countedSessionActivitiesAwaitingPlan, {activityId});
    analyticsRoomWithRecord(0, filesSession: true);
    expect(client.countedSessionActivitiesAwaitingPlan, {
      activityId,
    }, reason: 'a filed session still has its goals in its plan');
  });

  // client#9698: a session counts as its XP is earned, saved or not.
  test('a session still running waits for its plan too', () async {
    registerSession(saved: false);
    expect(client.countedSessionActivitiesAwaitingPlan, {activityId});
  });

  test('a session still running counts toward the record', () async {
    stubOutline();
    registerCourse();
    registerSession(saved: false, awardedGoals: 2);
    storePlan();
    await readXp();
    final analyticsRoom = analyticsRoomWithRecord(null);

    await CourseProgressWriter(
      readUses: (_) async => const [],
    ).update(analyticsRoom, 'es');

    // The session's 300 and its two goals, and the word's 50.
    final written = FakeMatrixApi.calledEndpoints[progressWrites().single]!;
    expect(written.single.toString(), contains('"xp":${350 + 2 * kGoalXp}'));
  });

  test('a lower figure is not written while the plan loads', () async {
    stubOutline();
    registerCourse();
    registerSession();
    await readXp();
    // Written while the plan was loaded: the session's 300 and the word's 50.
    final analyticsRoom = analyticsRoomWithRecord(350);

    await CourseProgressWriter(
      readUses: (_) async => const [],
    ).update(analyticsRoom, 'es');

    expect(progressWrites(), isEmpty);
  });

  test('a filed session\'s goals hold a lower figure too', () async {
    stubOutline();
    registerCourse();
    registerSession();
    await readXp();
    // Written while the plan was loaded: the session's 300, the word's 50, and
    // two goals the plan lists for the learner's role. Filed, the session
    // still counts while its plan reloads, but its goals don't.
    final analyticsRoom = analyticsRoomWithRecord(
      350 + 2 * kGoalXp,
      filesSession: true,
    );

    await CourseProgressWriter(
      readUses: (_) async => const [],
    ).update(analyticsRoom, 'es');

    expect(progressWrites(), isEmpty);
  });

  test('a higher figure is written while the plan loads', () async {
    stubOutline();
    registerCourse();
    registerSession();
    await readXp();
    final analyticsRoom = analyticsRoomWithRecord(20);

    await CourseProgressWriter(
      readUses: (_) async => const [],
    ).update(analyticsRoom, 'es');

    expect(progressWrites(), hasLength(1));
  });

  // CLIENT-FA2: a plan that left the cache between the read of the ring and
  // the read of its split took the goals out of one of them only. The plan
  // lapses before each read of the session in turn, so the test holds however
  // many times the check reads it.
  test('a plan that lapses during the check parts no figure', () async {
    stubOutline();
    registerCourse();
    final session = registerSession(awardedGoals: 5);
    await readXp();
    final analyticsRoom = analyticsRoomWithRecord(0, filesSession: true);
    expect(session.ownCompletedGoals, isEmpty);
    storePlan();
    expect(session.ownCompletedGoals, hasLength(5));

    var lapses = 0;
    while (true) {
      storePlan();
      var readsLeft = lapses;
      var lapsed = false;
      session.beforeRead = () {
        if (lapsed || readsLeft-- > 0) return;
        lapsed = true;
        lapsePlan();
      };
      await CourseProgressWriter(
        readUses: (_) async => const [],
      ).update(analyticsRoom, 'es');
      session.beforeRead = null;
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        isNot(contains('mission-split-mismatch:$missionId')),
        reason: 'the plan lapsed before read $lapses of the session',
      );
      if (!lapsed) break;
      lapses++;
    }
    expect(lapses, greaterThan(0), reason: 'the plan never lapsed');
  });

  // CLIENT-FA3: the replay counted the goals again, seconds after the ring.
  test('a plan that lapses before the replay still gets a date', () async {
    stubOutline();
    registerCourse();
    registerSession(awardedGoals: 5);
    // Complete only with the session's goals: 900 and 50, and 250 for them.
    await readXp(sessionXp: 900);
    final analyticsRoom = analyticsRoomWithRecord(null, filesSession: true);
    storePlan();

    var replays = 0;
    await CourseProgressWriter(
      readUses: (language) async {
        replays++;
        lapsePlan();
        return analytics.store[language]!;
      },
    ).update(analyticsRoom, 'es');

    expect(replays, 1);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      isNot(contains('course-progress-replay:$courseRoomId:$missionId')),
    );
    final written = FakeMatrixApi.calledEndpoints[progressWrites().single]!;
    // The goals were awarded after the session's uses, so they completed the
    // Mission.
    expect(
      written.single.toString(),
      contains('"first_completed_at":"2026-05-01T12:00:00.000Z"'),
    );
  });

  test('a completion is not dated until the plans are loaded', () async {
    stubOutline();
    registerCourse();
    registerSession(awardedGoals: 5);
    await readXp(sessionXp: 900);
    // Practice a month after the goals were awarded completes the Mission
    // without them; with them, the awards already had.
    analytics.store['es']!.add(
      use(lemma: 'casa', xp: 100, ts: DateTime.utc(2026, 6, 1)),
    );
    await cache.refresh();
    final analyticsRoom = analyticsRoomWithRecord(null, filesSession: true);
    final writer = CourseProgressWriter(
      readUses: (language) async {
        // The plan lands while the uses are read.
        storePlan();
        return analytics.store[language]!;
      },
    );
    String lastWritten() =>
        FakeMatrixApi.calledEndpoints[progressWrites().single]!.last.toString();

    await writer.update(analyticsRoom, 'es');
    expect(lastWritten(), contains('"completed":true'));
    expect(lastWritten(), isNot(contains('"first_completed_at"')));

    storePlan();
    await writer.update(analyticsRoom, 'es');
    expect(
      lastWritten(),
      contains('"first_completed_at":"2026-05-01T12:00:00.000Z"'),
    );
  });

  // client#10087: the numbers only go up, so one written from figures that are
  // still loading, or lost to another device's older copy, would stay wrong.
  group('the stars record', () {
    List<CanDoStars> written() => [
      for (final MapEntry(key: path, value: bodies)
          in FakeMatrixApi.calledEndpoints.entries)
        if (path.contains('/state/${PangeaEventTypes.canDoStars}'))
          for (final body in bodies)
            CanDoStars.fromJson(
              jsonDecode(body.toString()) as Map<String, Object?>,
            )!,
    ];
    (int, int) figures(CanDoStars stars) =>
        (stars.bestXpOf(missionId), stars.starsOf(missionId));
    void sync(Room analyticsRoom, {required int bestXp, required int stars}) =>
        analyticsRoom.setState(
          stateEvent(
            analyticsRoom,
            type: PangeaEventTypes.canDoStars,
            content: CanDoStars({
              missionId: CanDoBest(bestXp: bestXp, stars: stars),
            }).toJson(),
          ),
        );

    /// The learner's 1,000 in the session and 50 on its word.
    Future<Room> withXp() async {
      stubOutline();
      registerCourse();
      registerSession();
      await readXp(sessionXp: 1000);
      return analyticsRoomWithRecord(null, filesSession: true);
    }

    CourseProgressWriter newWriter() =>
        CourseProgressWriter(readUses: (_) async => const []);

    test('waits for the plans, then is written once', () async {
      final analyticsRoom = await withXp();
      final writer = newWriter();
      await writer.update(analyticsRoom, 'es');
      expect(written(), isEmpty);

      storePlan();
      await writer.update(analyticsRoom, 'es');
      expect(figures(written().single), (1050, 1));

      sync(analyticsRoom, bestXp: 1050, stars: 1);
      await writer.update(analyticsRoom, 'es');
      expect(written(), hasLength(1));
    });

    test('waits for a course whose Can-Dos could not be read', () async {
      final analyticsRoom = await withXp();
      storePlan();
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
          Result.error(StateError('unreachable'));
      await newWriter().update(analyticsRoom, 'es');
      expect(written(), isEmpty);
    });

    test('waits until the merged Can-Dos are known', () async {
      final analyticsRoom = await withXp();
      storePlan();
      analyticsRoom.setState(
        stateEvent(
          analyticsRoom,
          type: PangeaEventTypes.canDoStars,
          content: CanDoStars(const {
            'merged': CanDoBest(bestXp: 800, stars: 0),
          }).toJson(),
        ),
      );
      CanDoMergesRepo.resetForTest();
      CanDoMergesRepo.debugReadRows = () async => throw StateError('offline');
      await newWriter().update(analyticsRoom, 'es');
      expect(written(), isEmpty);

      CanDoMergesRepo.resetForTest();
      CanDoMergesRepo.debugReadRows = () async => const [
        {'id': 'merged', 'merged_into': 'stable'},
        {
          'id': missionId,
          'res': {'stable_id': 'stable'},
        },
      ];
      await newWriter().update(analyticsRoom, 'es');
      expect(figures(written().single), (1050, 1));
      expect(written().single.bestXpOf('merged'), 800);
    });

    test('waits while an unfinished upload may count uses twice', () async {
      final analyticsRoom = await withXp();
      storePlan();
      var heldOnce = false;
      final writer = CourseProgressWriter(
        readUses: (_) async => const [],
        usesHeldOnce: (_) async => heldOnce,
      );
      await writer.update(analyticsRoom, 'es');
      expect(written(), isEmpty);
      expect(progressWrites(), isEmpty);

      heldOnce = true;
      await writer.update(analyticsRoom, 'es');
      expect(figures(written().single), (1050, 1));
    });

    test('is written again when a lower one syncs over it', () async {
      final analyticsRoom = await withXp();
      storePlan();
      final writer = newWriter();
      sync(analyticsRoom, bestXp: 2300, stars: 2);
      await writer.update(analyticsRoom, 'es');
      expect(written(), isEmpty);

      // Another device, writing from an older copy.
      sync(analyticsRoom, bestXp: 1500, stars: 1);
      await writer.update(analyticsRoom, 'es', newCompletionsOnly: true);
      expect(figures(written().single), (2300, 2));
    });

    test('between uploads, only a new star is written', () async {
      final analyticsRoom = await withXp();
      storePlan();
      sync(analyticsRoom, bestXp: 1010, stars: 1);
      final writer = newWriter();
      await writer.update(analyticsRoom, 'es', newCompletionsOnly: true);
      expect(written(), isEmpty);

      sync(analyticsRoom, bestXp: 1010, stars: 0);
      await newWriter().update(analyticsRoom, 'es', newCompletionsOnly: true);
      expect(figures(written().single), (1050, 1));
    });
  });

  // client#9698: XP from a session still running comes off if the learner
  // leaves it, which can be before the next upload writes the record, and the
  // record is what keeps a Mission complete.
  group('between uploads', () {
    List<String> written() => [
      for (final body
          in FakeMatrixApi.calledEndpoints[progressWrites().single]!)
        body.toString(),
    ];
    String? firstCompletedAt(String record) =>
        RegExp(r'"first_completed_at":"([^"]+)"').firstMatch(record)?.group(1);

    /// A running session's 960 and the word's 50 complete the Mission, which
    /// the record holds at 900.
    Future<Room> completedInRunningSession() async {
      stubOutline();
      registerCourse();
      registerSession(saved: false);
      storePlan();
      await readXp(sessionXp: 960);
      return analyticsRoomWithRecord(900);
    }

    test('a Mission newly complete is recorded at once', () async {
      final analyticsRoom = await completedInRunningSession();

      await CourseProgressWriter(
        readUses: (language) async => analytics.store[language]!,
      ).update(analyticsRoom, 'es', newCompletionsOnly: true);

      expect(written().single, contains('"completed":true'));
      expect(
        firstCompletedAt(written().single),
        at(1).toUtc().toIso8601String(),
      );
    });

    test('XP that completes nothing waits for the full check', () async {
      stubOutline();
      registerCourse();
      registerSession(saved: false);
      storePlan();
      await readXp();
      final analyticsRoom = analyticsRoomWithRecord(300);
      final writer = CourseProgressWriter(readUses: (_) async => const []);

      await writer.update(analyticsRoom, 'es', newCompletionsOnly: true);
      expect(progressWrites(), isEmpty);

      await writer.update(analyticsRoom, 'es');
      expect(written().single, contains('"xp":350'));
    });

    test(
      'a Mission recorded complete stays so when the learner leaves',
      () async {
        final analyticsRoom = await completedInRunningSession();
        final writer = CourseProgressWriter(
          readUses: (language) async => analytics.store[language]!,
        );
        await writer.update(analyticsRoom, 'es', newCompletionsOnly: true);
        final completedAt = firstCompletedAt(written().single);
        expect(completedAt, isNotNull);

        // The SDK drops a room the learner left from the client's rooms.
        client.rooms.removeWhere((room) => room.id == sessionId);
        await writer.update(analyticsRoom, 'es');

        expect(written(), hasLength(2));
        expect(written().last, matches(RegExp(r'"xp":50\b')));
        expect(written().last, contains('"completed":true'));
        expect(firstCompletedAt(written().last), completedAt);
      },
    );

    test('a full check asked for during a narrow one runs in full', () async {
      stubOutline();
      registerCourse();
      registerSession(saved: false);
      storePlan();
      await readXp();
      final analyticsRoom = analyticsRoomWithRecord(300);
      final upload = Completer<bool>();
      final writer = CourseProgressWriter(
        readUses: (_) async => const [],
        usesHeldOnce: (_) => upload.future,
      );

      final narrow = writer.update(
        analyticsRoom,
        'es',
        newCompletionsOnly: true,
      );
      unawaited(writer.update(analyticsRoom, 'es'));
      unawaited(writer.update(analyticsRoom, 'es', newCompletionsOnly: true));
      upload.complete(true);
      await narrow;
      expect(progressWrites(), isEmpty, reason: 'the narrow check wrote');
      // The waiting check starts as the narrow one ends.
      for (var i = 0; i < 100 && progressWrites().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      expect(written().single, contains('"xp":350'));
    });
  });
}

/// A session room that says when its state is about to be read.
class _SessionRoom extends Room {
  _SessionRoom({
    required super.id,
    required super.client,
    required super.membership,
  });

  void Function()? beforeRead;

  @override
  StrippedStateEvent? getState(String typeKey, [String stateKey = '']) {
    beforeRead?.call();
    return super.getState(typeKey, stateKey);
  }
}

class _Analytics implements AnalyticsDataService {
  @override
  final AnalyticsUpdateDispatcher updateDispatcher = _Dispatcher();

  @override
  Completer<void> initCompleter = Completer<void>()..complete();

  @override
  Object? initError;

  @override
  bool get hasInitError => initError != null;

  String? loaded;

  @override
  String? get initializedLanguage => loaded;

  final Map<String, List<OneConstructUse>> store = {};

  @override
  Future<List<GoalRecord>> getGoalRecords(String language) async => const [];

  @override
  Future<List<OneConstructUse>> getUses(
    String language, {
    int? count,
    String? roomId,
    DateTime? since,
    List<ConstructUseTypeEnum>? types,
    bool filterCapped = true,
  }) async => store[language] ?? const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Dispatcher implements AnalyticsUpdateDispatcher {
  @override
  final StreamController<AnalyticsStreamUpdate> constructUpdateStream =
      StreamController<AnalyticsStreamUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Users implements UserController {
  _Users(this.userL2);

  @override
  LanguageModel? userL2;

  @override
  String? get userL1Code => 'en';

  @override
  final StreamController<LanguageUpdate> languageStream =
      StreamController<LanguageUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Matrix implements MatrixState {
  _Matrix(this.analytics);

  final AnalyticsDataService analytics;

  @override
  AnalyticsDataService? get analyticsServiceIfExists => analytics;

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_Matrix';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Controller implements PangeaController {
  _Controller(this.userController, this.matrixState);

  @override
  final UserController userController;

  @override
  final MatrixState matrixState;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
