import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import '../activity_session_fixtures.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// A previewed course's map ranks toward that course's next Can-Do, read from
/// its own list where its room preview returns one (client#9848).
void main() {
  setUp(() {
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    MissionXpCache.instance.seed();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async => Result.value(
      QuestOutline(
        quest: QuestPlan(
          id: id,
          name: '',
          description: '',
          targetLanguage: 'es',
          sequence: const [
            QuestObjectiveStep(
              objective: LearningObjective(id: 'lo-1', objective: ''),
              wasMinted: false,
            ),
            QuestObjectiveStep(
              objective: LearningObjective(id: 'lo-2', objective: ''),
              wasMinted: false,
            ),
          ],
        ),
        groups: [_group('lo-1', 'a1'), _group('lo-2', 'b1')],
      ),
    );
  });
  tearDown(() {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
  });

  final ownList = CourseListRules(
    missions: CourseMissionsEvent.tryParse(
      copyContent({
        'lo-2': ['b1'],
        'lo-1': ['a1'],
      }),
    ),
  );

  /// The map of a learner who has joined no course.
  Future<WorldMapPinsManager> openMap() async {
    final client = await getTestClient();
    addTearDown(client.dispose);
    final manager = WorldMapPinsManager();
    await manager.rebuildObjectiveCache(client);
    return manager;
  }

  String? nextCanDo(WorldMapPinsManager manager) =>
      manager.progression.forCourse('q1')?.anchorMissionId;

  test('an outline that throws is reported, not swallowed', () async {
    ErrorHandler.resetReportedOnceKeysForTest();
    addTearDown(ErrorHandler.resetReportedOnceKeysForTest);
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) =>
        throw StateError('outline bug');
    final manager = WorldMapPinsManager();
    await manager.ensureScopedCourseOutline(
      const CoursePreviewMapContext('q-throws'),
    );
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('world-map-scoped-outline:q-throws:StateError'),
    );
  });

  test('a plan picked in "Start my own" ranks toward the plan\'s first '
      'Can-Do', () async {
    final manager = await openMap();
    await manager.ensureScopedCourseOutline(
      const CoursePreviewMapContext('q1'),
    );
    expect(nextCanDo(manager), 'lo-1');
  });

  test(
    'a previewed course ranks toward the first Can-Do of its own list',
    () async {
      final manager = await openMap();
      await manager.ensureScopedCourseOutline(
        const CoursePreviewMapContext('q1', roomId: '!a'),
        rules: ownList,
      );
      expect(nextCanDo(manager), 'lo-2');
    },
  );

  test(
    'previewing another course on the same plan reads that course',
    () async {
      final manager = await openMap();
      await manager.ensureScopedCourseOutline(
        const CoursePreviewMapContext('q1', roomId: '!a'),
        rules: ownList,
      );
      await manager.ensureScopedCourseOutline(
        const CoursePreviewMapContext('q1', roomId: '!b'),
      );
      expect(nextCanDo(manager), 'lo-1');
    },
  );

  test(
    'a joined course on the same plan does not stand in for the preview',
    () async {
      final client = await getTestClient();
      addTearDown(client.dispose);
      final joined = Room(
        id: '!joined:fakeServer.notExisting',
        client: client,
        membership: Membership.join,
      );
      putState(joined, EventTypes.RoomCreate, {
        'type': RoomCreationTypes.mSpace,
      });
      putState(
        joined,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
      );
      client.rooms.add(joined);
      final manager = WorldMapPinsManager();
      await manager.rebuildObjectiveCache(client);

      await manager.ensureScopedCourseOutline(
        const CoursePreviewMapContext('q1', roomId: '!a'),
        rules: ownList,
      );
      expect(nextCanDo(manager), 'lo-2');
    },
  );

  // A learner's Try again can come while the map still waits on its other
  // courses, after this one's read has failed (client#9828).
  test('a queued rebuild reads again a course whose read failed in the one '
      'running; without it the call is dropped', () async {
    final client = await getTestClient();
    addTearDown(client.dispose);
    final joined = Room(
      id: '!joined:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    putState(joined, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(
      joined,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
    );
    putState(
      joined,
      PangeaEventTypes.courseMissions,
      copyContent({
        'lo-1': ['a1'],
      }),
    );
    client.rooms.add(joined);
    var reads = 0;
    late Completer<void> failRead;
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
      reads++;
      await failRead.future;
      return Result.error(Exception('no connection'));
    };
    final manager = WorldMapPinsManager();

    for (final (queue, expected) in [(false, 1), (true, 2)]) {
      reads = 0;
      failRead = Completer();
      final running = manager.rebuildObjectiveCache(client);
      await manager.rebuildObjectiveCache(client, queue: queue);
      failRead.complete();
      await running;
      expect(reads, expected, reason: 'queue: $queue');
    }
  });
}

QuestObjectiveGroup _group(String loId, String activityId) =>
    QuestObjectiveGroup(
      objective: LearningObjective(id: loId, objective: ''),
      activities: [
        QuestActivity(
          activityId: activityId,
          plan: twoRoleActivityPlan(activityId: activityId),
        ),
      ],
    );
