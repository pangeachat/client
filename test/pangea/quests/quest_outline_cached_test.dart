import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';

/// #10221 — [QuestRepo.cachedOutline] answers from the memo row
/// [QuestRepo.outline] would answer from, without waiting, so a surface that
/// mounts over a course another surface already read can draw that course on
/// its first frame. It must never answer for a read [QuestRepo.outline] would
/// still make.
void main() {
  const roomId = '!course:fakeServer.notExisting';
  const outline = QuestOutline(
    quest: QuestPlan(
      id: 'quest-1',
      name: 'Quest',
      description: '',
      targetLanguage: 'es',
      sequence: [],
    ),
    groups: [],
  );

  setUp(() {
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
  });

  tearDown(() {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
  });

  test('nothing until a read has answered, then that answer', () async {
    final read = Completer<Result<QuestOutline>>();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) => read.future;

    expect(QuestRepo.cachedOutline('quest-1', courseRoomId: roomId), isNull);
    final reading = QuestRepo.outline('quest-1', courseRoomId: roomId);
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId),
      isNull,
      reason: 'a read still in flight is not an answer yet',
    );

    read.complete(Result.value(outline));
    await reading;
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId)?.asValue?.value,
      same(outline),
    );
  });

  test(
    'a failure that may pass is not kept, so it is never answered',
    () async {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
          Result.error(Exception('timeout'));

      await QuestRepo.outline('quest-1', courseRoomId: roomId);
      expect(QuestRepo.cachedOutline('quest-1', courseRoomId: roomId), isNull);
    },
  );

  test('a quest the server confirmed removed is answered as removed', () async {
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.error(MissingQuestException());

    await QuestRepo.outline('quest-1', courseRoomId: roomId);
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId)?.asError?.error,
      isA<MissingQuestException>(),
    );
  });

  test('it answers only for the row the read was kept under', () async {
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(outline);

    await QuestRepo.outline('quest-1', courseRoomId: roomId, copyRevision: 2);
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId, copyRevision: 2),
      isNotNull,
    );
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId),
      isNull,
      reason: 'another revision of the course list is another row',
    );
    expect(
      QuestRepo.cachedOutline('quest-1', copyRevision: 2),
      isNull,
      reason: 'a read without the course room is another row',
    );

    QuestRepo.debugDisplayL1 = 'fr';
    expect(
      QuestRepo.cachedOutline('quest-1', courseRoomId: roomId, copyRevision: 2),
      isNull,
      reason: 'the display language is part of the row',
    );
  });
}
