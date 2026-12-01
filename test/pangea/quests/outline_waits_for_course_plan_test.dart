import 'package:async/async.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../get_test_client.dart';

/// #9875 — a course created by a claim reaches the app as joined before its
/// `pangea.course_plan` state, so the course page read no plan id, showed
/// "This course is no longer available" (with "Add a course plan" for the
/// teacher) and never looked again. The loader now waits a bounded time for
/// the plan, reloads when it lands, and reports a plan that never does.
void main() {
  late Client client;

  const userId = '@test:fakeServer.notExisting';

  /// Every quest id [QuestRepo.outline] was asked for, in order.
  late List<String> readQuestIds;

  setUp(() async {
    client = await getTestClient();
    readQuestIds = [];
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    MissionXpCache.instance.seed();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
      readQuestIds.add(id);
      return Result.value(
        QuestOutline(
          quest: QuestPlan(
            id: id,
            name: 'Quest',
            description: '',
            targetLanguage: 'de',
            sequence: const [],
          ),
          groups: const [],
        ),
      );
    };
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  /// A course space as the claim delivers it: joined, no plan state yet.
  Room joinedCourse(String roomId, {Membership membership = Membership.join}) {
    final room = Room(id: roomId, client: client, membership: membership);
    client.rooms.add(room);
    return room;
  }

  void setPlan(Room room, String questId) => room.setState(
    Event(
      type: PangeaEventTypes.coursePlan,
      content: CoursePlanEvent(uuid: questId).toJson(),
      stateKey: '',
      senderId: userId,
      eventId: '\$plan_$questId',
      originServerTs: DateTime.utc(2026, 1, 1, 12),
      room: room,
    ),
  );

  String reportKey(String roomId) => 'course-plan-not-arrived:$roomId';

  test('a plan that arrives after its course loads the outline, with no '
      'missing-course state on the way', () {
    const roomId = '!arrives:fakeServer.notExisting';
    fakeAsync((async) {
      final room = joinedCourse(roomId);
      final loader = QuestObjectivesLoader(client: client);
      final seen = <AsyncState<QuestOutline>>[];
      loader.questLoader.addListener(() => seen.add(loader.questLoader.value));

      loader.loadOutline(null, courseRoomId: roomId);
      async.flushMicrotasks();
      expect(loader.questLoader.value, isA<AsyncLoading>());

      async.elapse(const Duration(seconds: 1));
      setPlan(room, 'quest-1');
      async.flushMicrotasks();

      expect(readQuestIds, ['quest-1']);
      expect(loader.questLoader.value, isA<AsyncLoaded>());

      // The wait for the first load must not fire over the loaded outline.
      async.elapse(QuestObjectivesLoader.planArrivalWait);
      expect(loader.questLoader.value, isA<AsyncLoaded>());
      expect(seen.whereType<AsyncError>(), isEmpty);
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        isNot(contains(reportKey(roomId))),
      );
      loader.dispose();
    });
  });

  test('a plan that never arrives ends in the missing-course state, '
      'reported', () {
    const roomId = '!never:fakeServer.notExisting';
    fakeAsync((async) {
      joinedCourse(roomId);
      final loader = QuestObjectivesLoader(client: client);

      loader.loadOutline(null, courseRoomId: roomId);
      async.elapse(
        QuestObjectivesLoader.planArrivalWait - const Duration(seconds: 1),
      );
      expect(loader.questLoader.value, isA<AsyncLoading>());

      async.elapse(const Duration(seconds: 1));
      final state = loader.questLoader.value;
      expect(state, isA<AsyncError>());
      expect((state as AsyncError).error, isA<MissingQuestException>());
      expect(ErrorHandler.reportedOnceKeysForTest, contains(reportKey(roomId)));
      expect(readQuestIds, isEmpty);
      loader.dispose();
    });
  });

  test('a plan that lands after the wait still replaces the missing-course '
      'state', () {
    const roomId = '!late:fakeServer.notExisting';
    fakeAsync((async) {
      final room = joinedCourse(roomId);
      final loader = QuestObjectivesLoader(client: client);

      loader.loadOutline(null, courseRoomId: roomId);
      async.elapse(QuestObjectivesLoader.planArrivalWait);
      expect(loader.questLoader.value, isA<AsyncError>());

      setPlan(room, 'quest-1');
      async.flushMicrotasks();

      expect(readQuestIds, ['quest-1']);
      expect(loader.questLoader.value, isA<AsyncLoaded>());
      loader.dispose();
    });
  });

  test('a replaced plan reloads the outline for the new one', () {
    const roomId = '!replaced:fakeServer.notExisting';
    fakeAsync((async) {
      final room = joinedCourse(roomId);
      setPlan(room, 'quest-1');
      final loader = QuestObjectivesLoader(client: client);

      loader.loadOutline('quest-1', courseRoomId: roomId);
      async.flushMicrotasks();
      // The same plan id again (a state re-delivery) reads nothing new.
      setPlan(room, 'quest-1');
      async.flushMicrotasks();
      expect(readQuestIds, ['quest-1']);

      setPlan(room, 'quest-2');
      async.flushMicrotasks();
      expect(readQuestIds, ['quest-1', 'quest-2']);
      loader.dispose();
    });
  });

  test("another course's plan reloads nothing", () {
    const roomId = '!mine:fakeServer.notExisting';
    fakeAsync((async) {
      joinedCourse(roomId);
      final other = joinedCourse('!other:fakeServer.notExisting');
      final loader = QuestObjectivesLoader(client: client);

      loader.loadOutline(null, courseRoomId: roomId);
      setPlan(other, 'quest-other');
      async.flushMicrotasks();

      expect(readQuestIds, isEmpty);
      expect(loader.questLoader.value, isA<AsyncLoading>());
      loader.dispose();
    });
  });

  test('a course the learner has not joined, or a preview with no plan, '
      'shows the missing-course state at once', () {
    fakeAsync((async) {
      joinedCourse(
        '!invited:fakeServer.notExisting',
        membership: Membership.invite,
      );
      final loader = QuestObjectivesLoader(client: client);

      loader.loadOutline(null, courseRoomId: '!invited:fakeServer.notExisting');
      expect(loader.questLoader.value, isA<AsyncError>());

      loader.loadOutline(null);
      expect(loader.questLoader.value, isA<AsyncError>());
      loader.dispose();
    });
  });

  test('a disposed loader neither reloads nor reports', () {
    const roomId = '!disposed:fakeServer.notExisting';
    fakeAsync((async) {
      final room = joinedCourse(roomId);
      final loader = QuestObjectivesLoader(client: client);
      loader.loadOutline(null, courseRoomId: roomId);
      loader.dispose();

      setPlan(room, 'quest-1');
      async.elapse(QuestObjectivesLoader.planArrivalWait);

      expect(readQuestIds, isEmpty);
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        isNot(contains(reportKey(roomId))),
      );
    });
  });
}
