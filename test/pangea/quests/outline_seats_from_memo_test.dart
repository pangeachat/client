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
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// #10221 — the course card and its collapsed bar each own a loader, and
/// collapsing or opening the card mounts a fresh one over the course the
/// other just read. The fresh loader went through loading while the outline
/// memo answered, so the incoming widget drew no Can-Do circles on its first
/// frame. A memoized answer is now seated in the call that asks for it.
void main() {
  const userId = '@test:fakeServer.notExisting';
  const roomId = '!course:fakeServer.notExisting';

  late Client client;

  /// Every quest id the outline read layer was asked for, in order.
  late List<String> readQuestIds;

  /// What the read layer answers.
  late Result<QuestOutline> answer;

  /// Every state the incoming loader passed through.
  late List<AsyncState<QuestOutline>> seen;

  setUp(() async {
    client = await getTestClient();
    readQuestIds = [];
    seen = [];
    answer = Result.value(
      const QuestOutline(
        quest: QuestPlan(
          id: 'quest-1',
          name: 'Quest',
          description: '',
          targetLanguage: 'es',
          sequence: [],
        ),
        groups: [],
      ),
    );
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    MissionXpCache.instance.seed();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
      readQuestIds.add(id);
      return answer;
    };
    final room = Room(id: roomId, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: PangeaEventTypes.coursePlan,
        content: CoursePlanEvent(uuid: 'quest-1').toJson(),
        stateKey: '',
        senderId: userId,
        eventId: '\$plan',
        originServerTs: DateTime.utc(2026, 1, 1, 12),
        room: room,
      ),
    );
    giveCourseItsList(room, const {});
    client.rooms.add(room);
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  /// The outgoing card or bar: it reads the course, and the read lands
  /// before the collapse or the expand drops it.
  void readByOutgoing(FakeAsync async) {
    final outgoing = QuestObjectivesLoader(client: client);
    outgoing.loadOutline('quest-1', courseRoomId: roomId);
    async.flushMicrotasks();
    outgoing.dispose();
  }

  /// The incoming widget's loader, asked for the course. Returned before any
  /// microtask has run: what that widget's first frame reads.
  QuestObjectivesLoader startIncoming() {
    final incoming = QuestObjectivesLoader(client: client);
    incoming.questLoader.addListener(
      () => seen.add(incoming.questLoader.value),
    );
    incoming.loadOutline('quest-1', courseRoomId: roomId);
    return incoming;
  }

  test('a course another loader read is loaded in the call that asks', () {
    fakeAsync((async) {
      readByOutgoing(async);
      final incoming = startIncoming();

      expect(incoming.questLoader.value, isA<AsyncLoaded>());
      expect(seen.whereType<AsyncLoading>(), isEmpty);

      async.flushMicrotasks();
      expect(readQuestIds, ['quest-1'], reason: 'answered from the memo');
      incoming.dispose();
    });
  });

  test('a quest the server confirmed removed is the removed state at once', () {
    answer = Result.error(MissingQuestException());
    fakeAsync((async) {
      readByOutgoing(async);
      final incoming = startIncoming();

      final state = incoming.questLoader.value;
      expect(state, isA<AsyncError>());
      expect((state as AsyncError).error, isA<MissingQuestException>());
      expect(seen.whereType<AsyncLoading>(), isEmpty);
      incoming.dispose();
    });
  });

  test('a course nobody has read loads as before', () {
    fakeAsync((async) {
      final incoming = startIncoming();
      expect(incoming.questLoader.value, isA<AsyncLoading>());

      async.flushMicrotasks();
      expect(incoming.questLoader.value, isA<AsyncLoaded>());
      expect(readQuestIds, ['quest-1']);
      incoming.dispose();
    });
  });
}
