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
}
