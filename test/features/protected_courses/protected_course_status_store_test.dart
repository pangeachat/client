import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';

/// Which syncs re-read `/mine`: only those that can change it.
void main() {
  const me = '@me:x';
  const space = '!course:x';
  const chat = '!chat:x';

  bool? isSpace(String roomId) => switch (roomId) {
    space => true,
    chat => false,
    _ => null,
  };

  MatrixEvent event(String type, {String? stateKey, String sender = '@t:x'}) =>
      MatrixEvent(
        type: type,
        content: const {},
        senderId: sender,
        eventId: '\$e',
        originServerTs: DateTime.now(),
        stateKey: stateKey,
      );

  SyncUpdate joined(String roomId, MatrixEvent e) => SyncUpdate(
    nextBatch: 'n',
    rooms: RoomsUpdate(
      join: {
        roomId: JoinedRoomUpdate(timeline: TimelineUpdate(events: [e])),
      },
    ),
  );

  bool touches(SyncUpdate update) =>
      touchesProtectedStatus(update, me, isSpace);

  test('a course turning Protected or changing its controls', () {
    expect(touches(joined(space, event('pangea.course_management'))), isTrue);
  });

  test("graduation's power-level change in a course", () {
    expect(touches(joined(space, event(EventTypes.RoomPowerLevels))), isTrue);
  });

  test('the account joining or leaving a course', () {
    expect(
      touches(joined(space, event(EventTypes.RoomMember, stateKey: me))),
      isTrue,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(
            leave: {
              space: LeftRoomUpdate(
                timeline: TimelineUpdate(
                  events: [event(EventTypes.RoomMember, stateKey: me)],
                ),
              ),
            },
          ),
        ),
      ),
      isTrue,
    );
  });

  test('a room the client does not know yet counts', () {
    expect(
      touches(joined('!new:x', event(EventTypes.RoomMember, stateKey: me))),
      isTrue,
    );
  });

  test('not: someone else joining, a message, or a plain chat', () {
    expect(
      touches(joined(space, event(EventTypes.RoomMember, stateKey: '@b:x'))),
      isFalse,
    );
    expect(touches(joined(space, event(EventTypes.Message))), isFalse);
    expect(touches(joined(chat, event(EventTypes.RoomPowerLevels))), isFalse);
    expect(touches(SyncUpdate(nextBatch: 'n')), isFalse);
  });

  group('removedFromCourseChats', () {
    MatrixEvent leave(Map<String, Object?> content, {String stateKey = me}) =>
        MatrixEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'leave', ...content},
          senderId: me,
          eventId: '\$leave',
          originServerTs: DateTime.now(),
          stateKey: stateKey,
        );

    SyncUpdate left(MatrixEvent e) => SyncUpdate(
      nextBatch: 'n',
      rooms: RoomsUpdate(
        leave: {
          chat: LeftRoomUpdate(timeline: TimelineUpdate(events: [e])),
        },
      ),
    );

    const mark = {'org.pangea.removed_by': 'in_course.other_courses'};

    test('the controls taking the account out of a course chat', () {
      expect(removedFromCourseChats(left(leave(mark)), me), isTrue);
    });

    test('not: a plain leave, another control, or someone else', () {
      expect(removedFromCourseChats(left(leave({})), me), isFalse);
      expect(
        removedFromCourseChats(
          left(leave({'org.pangea.removed_by': 'outside.other_courses'})),
          me,
        ),
        isFalse,
      );
      expect(
        removedFromCourseChats(left(leave(mark, stateKey: '@b:x')), me),
        isFalse,
      );
    });
  });
}
