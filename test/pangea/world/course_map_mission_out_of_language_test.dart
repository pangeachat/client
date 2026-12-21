import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import '../activity_session_fixtures.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// A joined course's map follows its Can-Do circles in every language
/// (client#9784): a course in another language than the learner's resolves
/// no progress, so the map reads the Can-Do on show from the course's outline.
void main() {
  const roomId = '!course:fakeServer.notExisting';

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
    CourseLanguageScope.debugTargetLanguage = null;
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
  });

  /// A manager whose cache holds one joined Spanish course, read while the
  /// learner's target language is [targetLanguage].
  Future<WorldMapPinsManager> joinedSpanishCourse(String targetLanguage) async {
    CourseLanguageScope.debugTargetLanguage = targetLanguage;
    final client = await getTestClient();
    addTearDown(client.dispose);
    final course = Room(
      id: roomId,
      client: client,
      membership: Membership.join,
    );
    putState(course, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(
      course,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
    );
    giveCourseItsList(course, {'lo-1': [], 'lo-2': []});
    client.rooms.add(course);
    // The map reads each course's language through the client it last
    // recomputed progress from, as it does on every sync.
    final manager = WorldMapPinsManager()..recomputeProgress(client);
    await manager.rebuildObjectiveCache(client);
    return manager;
  }

  CourseMapContext scope({String? missionId}) =>
      CourseMapContext('q1', spaceId: roomId, missionId: missionId);

  group('a course in another language', () {
    test('resolves no progress', () async {
      final manager = await joinedSpanishCourse('ru');
      expect(manager.progression.forCourse(roomId), isNull);
    });

    test('the map shows the Can-Do picked in the circles', () async {
      final manager = await joinedSpanishCourse('ru');
      expect(manager.selectedMissionFor(scope(missionId: 'lo-2')), 'lo-2');
      expect(manager.selectedMissionFor(scope(missionId: 'lo-1')), 'lo-1');
    });

    test('with nothing picked, the map shows the first Can-Do', () async {
      final manager = await joinedSpanishCourse('ru');
      expect(manager.selectedMissionFor(scope()), 'lo-1');
    });

    test('a scope naming another course shows nothing narrowed', () async {
      final manager = await joinedSpanishCourse('ru');
      expect(
        manager.selectedMissionFor(
          const CourseMapContext(
            'q1',
            spaceId: '!other:fakeServer.notExisting',
          ),
        ),
        isNull,
      );
    });
  });

  group('a course in the learner\'s language', () {
    test('resolves its progress, and the picked Can-Do is shown', () async {
      final manager = await joinedSpanishCourse('es');
      expect(manager.progression.forCourse(roomId), isNotNull);
      expect(manager.selectedMissionFor(scope(missionId: 'lo-2')), 'lo-2');
    });

    test('with nothing picked, the next Can-Do is shown', () async {
      final manager = await joinedSpanishCourse('es');
      expect(manager.selectedMissionFor(scope()), 'lo-1');
    });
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
