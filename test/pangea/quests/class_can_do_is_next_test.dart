import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../activity_session_fixtures.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// #9504 — a class reviewed lessons 7 and 8 for a test while the app sent its
/// students back to lesson 6. The course page opens on the Can-Do the
/// teacher's due dates put the class on, until the learner completes it.
void main() {
  late Client client;

  const questId = 'quest-1';
  const courseRoomId = '!course:fakeServer.notExisting';
  const loIds = ['lo-1', 'lo-2', 'lo-3', 'lo-4'];

  QuestOutline outline() => QuestOutline(
    quest: QuestPlan(
      id: questId,
      name: '',
      description: '',
      targetLanguage: 'es',
      sequence: [
        for (final id in loIds)
          QuestObjectiveStep(
            objective: LearningObjective(id: id, objective: id),
            wasMinted: false,
          ),
      ],
    ),
    groups: [
      for (final id in loIds)
        QuestObjectiveGroup(
          objective: LearningObjective(id: id, objective: id),
          activities: [
            QuestActivity(
              activityId: 'a-$id',
              plan: twoRoleActivityPlan(activityId: 'a-$id'),
            ),
          ],
        ),
    ],
  );

  /// The joined course, whose teacher dated each Can-Do [dueInDays] from now.
  void joinCourse({required List<int> dueInDays}) {
    final room = Room(
      id: courseRoomId,
      client: client,
      membership: Membership.join,
    );
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(room);
    putState(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: questId, l2: 'es').toJson(),
    );
    putCopy(
      room,
      {
        for (final id in loIds) id: ['a-$id'],
      },
      dueAt: {
        for (final (i, days) in dueInDays.indexed)
          loIds[i]: DateTime.now()
              .add(Duration(days: days))
              .toUtc()
              .toIso8601String(),
      },
    );
    client.rooms.add(room);
  }

  /// Saved sessions that complete [done].
  void complete(List<String> done) {
    final savedAt = DateTime.utc(2026, 1, 1, 12);
    String roomIdOf(String loId) => '!session-$loId:fakeServer.notExisting';
    for (final loId in done) {
      if (client.getRoomById(roomIdOf(loId)) != null) continue;
      client.rooms.add(
        activitySessionRoom(
          client,
          roomId: roomIdOf(loId),
          activityId: 'a-$loId',
          roles: {
            'r1': ActivityRoleModel(
              id: 'r1',
              userId: testSessionUserId,
              role: 'Fan',
              finishedAt: savedAt,
              archivedAt: savedAt,
            ),
          },
        ),
      );
    }
    MissionXpCache.instance.seed(
      xpByRoom: {
        for (final loId in done) roomIdOf(loId): kDefaultXpToCompleteObjective,
      },
    );
  }

  setUp(() async {
    client = await getTestClient();
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(outline());
    MissionXpCache.instance.seed();
    QuestObjectivesLoader.resetSharedForTest();
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  QuestObjectivesLoader newLoader() {
    final loader = QuestObjectivesLoader(client: client);
    addTearDown(loader.dispose);
    return loader;
  }

  String? shown(QuestObjectivesLoader loader) =>
      loader.currentObjectiveGroup?.objective.id;

  test('the course page opens on the class\'s Can-Do, then on what the '
      'learner missed, then goes on', () async {
    joinCourse(dueInDays: [-9, -2, 2, 9]);
    complete(['lo-1']);
    final loader = newLoader();
    await loader.loadOutline(questId, courseRoomId: courseRoomId);
    expect(shown(loader), 'lo-3');

    complete(['lo-1', 'lo-3']);
    await pumpEventQueue();
    expect(shown(loader), 'lo-2');

    complete(['lo-1', 'lo-2', 'lo-3']);
    await pumpEventQueue();
    expect(shown(loader), 'lo-4');
  });

  group('before the learner\'s progress is known', () {
    /// What the page shows on the frame its plan lands.
    Future<String?> firstShown() async {
      final loader = newLoader();
      String? first;
      loader.questLoader.addListener(() {
        if (loader.questLoader.value is AsyncLoaded) first ??= shown(loader);
      });
      await loader.loadOutline(questId, courseRoomId: courseRoomId);
      return first;
    }

    test('it shows the class\'s Can-Do', () async {
      joinCourse(dueInDays: [-9, -2, 2, 9]);
      expect(await firstShown(), 'lo-3');
    });

    test('it shows the first one when no date is still ahead', () async {
      joinCourse(dueInDays: [-30, -20, -10, -1]);
      expect(await firstShown(), 'lo-1');
    });
  });
}
