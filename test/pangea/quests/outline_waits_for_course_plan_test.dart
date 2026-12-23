import 'package:async/async.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../courses/course_missions_fixtures.dart';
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

  /// A course space as the claim delivers it: joined, no plan state yet, and
  /// its own Can-Do list unless [withList] is false.
  Room joinedCourse(
    String roomId, {
    Membership membership = Membership.join,
    bool withList = true,
  }) {
    final room = Room(id: roomId, client: client, membership: membership);
    if (withList) {
      giveCourseItsList(room, const {});
    } else {
      putPowerLevels(room);
    }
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

  // A course with no Can-Do list of its own shows none, never its quest's
  // (client#9828). This account is a member here, so its app saves nothing.
  group('a course with no list of its own', () {
    String listReportKey(String roomId) => 'course-list-unreadable:$roomId';

    test('loads while the list may be on its way, then says the list is not '
        'available, reported, and never reads the quest', () {
      const roomId = '!nolist:fakeServer.notExisting';
      fakeAsync((async) {
        final room = joinedCourse(roomId, withList: false);
        setPlan(room, 'quest-1');
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline('quest-1', courseRoomId: roomId);
        async.elapse(
          QuestObjectivesLoader.courseListArrivalWait -
              const Duration(seconds: 1),
        );
        expect(loader.questLoader.value, isA<AsyncLoading>());
        expect(
          ErrorHandler.reportedOnceKeysForTest,
          isNot(contains(listReportKey(roomId))),
        );

        async.elapse(const Duration(seconds: 1));
        expect(
          loader.questLoader.value,
          isA<AsyncError>().having(
            (e) => e.error,
            'error',
            isA<CourseListUnreadableException>().having(
              (e) => e.problem,
              'problem',
              CourseListProblem.missing,
            ),
          ),
        );
        expect(
          ErrorHandler.reportedOnceKeysForTest,
          contains(listReportKey(roomId)),
        );
        expect(readQuestIds, isEmpty);
        loader.dispose();
      });
    });

    test('a list that arrives during the wait loads the course', () {
      const roomId = '!listarrives:fakeServer.notExisting';
      fakeAsync((async) {
        final room = joinedCourse(roomId, withList: false);
        setPlan(room, 'quest-1');
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline('quest-1', courseRoomId: roomId);
        async.elapse(const Duration(seconds: 1));
        putCopy(room, const {});
        async.flushMicrotasks();
        expect(loader.questLoader.value, isA<AsyncLoaded>());

        async.elapse(QuestObjectivesLoader.courseListArrivalWait);
        expect(loader.questLoader.value, isA<AsyncLoaded>());
        expect(
          ErrorHandler.reportedOnceKeysForTest,
          isNot(contains(listReportKey(roomId))),
        );
        loader.dispose();
      });
    });

    test("a retry after the wait says so at once: the list is not on its "
        'way', () {
      const roomId = '!retry:fakeServer.notExisting';
      fakeAsync((async) {
        final room = joinedCourse(roomId, withList: false);
        setPlan(room, 'quest-1');
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline('quest-1', courseRoomId: roomId);
        async.elapse(QuestObjectivesLoader.courseListArrivalWait);
        expect(loader.questLoader.value, isA<AsyncError>());

        loader.retryLoad();
        expect(loader.questLoader.value, isA<AsyncError>());
        expect(readQuestIds, isEmpty);
        loader.dispose();
      });
    });

    test('a damaged list that arrives during the wait is shown as damaged', () {
      const roomId = '!damagedlater:fakeServer.notExisting';
      fakeAsync((async) {
        final room = joinedCourse(roomId, withList: false);
        setPlan(room, 'quest-1');
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline('quest-1', courseRoomId: roomId);
        async.elapse(const Duration(seconds: 1));
        putCopy(room, const {}, sender: kStudent);
        async.flushMicrotasks();
        expect(
          loader.questLoader.value,
          isA<AsyncError>().having(
            (e) => e.error,
            'error',
            isA<CourseListUnreadableException>().having(
              (e) => e.problem,
              'problem',
              CourseListProblem.damaged,
            ),
          ),
        );
        expect(readQuestIds, isEmpty);
        loader.dispose();
      });
    });

    test("a preview with no list says so at once, reported with the course's "
        'room: no sync brings a list to a course not joined', () {
      const roomId = '!preview:fakeServer.notExisting';
      fakeAsync((async) {
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline(
          'quest-1',
          previewRules: const CourseListRules.unreadable(
            CourseListProblem.missing,
          ),
          previewRoomId: roomId,
        );
        async.flushMicrotasks();
        expect(
          loader.questLoader.value,
          isA<AsyncError>().having(
            (e) => e.error,
            'error',
            isA<CourseListUnreadableException>()
                .having((e) => e.problem, 'problem', CourseListProblem.missing)
                .having((e) => e.roomId, 'roomId', roomId),
          ),
        );
        expect(
          ErrorHandler.reportedOnceKeysForTest,
          contains(listReportKey(roomId)),
        );
        expect(readQuestIds, isEmpty);
        loader.dispose();
      });
    });

    test('a damaged list is shown at once, reported', () {
      const roomId = '!damaged:fakeServer.notExisting';
      fakeAsync((async) {
        final room = joinedCourse(roomId, withList: false);
        setPlan(room, 'quest-1');
        putCopy(room, const {}, sender: kStudent);
        final loader = QuestObjectivesLoader(client: client);

        loader.loadOutline('quest-1', courseRoomId: roomId);
        async.flushMicrotasks();
        expect(
          loader.questLoader.value,
          isA<AsyncError>().having(
            (e) => e.error,
            'error',
            isA<CourseListUnreadableException>().having(
              (e) => e.problem,
              'problem',
              CourseListProblem.damaged,
            ),
          ),
        );
        expect(
          ErrorHandler.reportedOnceKeysForTest,
          contains(listReportKey(roomId)),
        );
        expect(readQuestIds, isEmpty);
        loader.dispose();
      });
    });
  });
}
