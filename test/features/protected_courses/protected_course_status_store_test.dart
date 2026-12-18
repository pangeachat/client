import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import '../../pangea/get_test_client.dart';

/// Answers `/mine` with each of [answers] in turn; everything else goes to
/// the SDK's fake server.
class _MineServer extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final List<(int, Object)> answers;

  _MineServer(this.answers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/course_management/mine')) {
      final (status, body) = answers.removeAt(0);
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
    }
    return _matrix.send(request);
  }
}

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

  test(
    'a refusal after a failed first read still learns the suspension',
    () async {
      databaseFactory = databaseFactoryFfi;
      final store = ProtectedCourseStatusStore.instance..clear();
      final client = await getTestClient(
        httpClient: _MineServer([
          (503, {'errcode': 'M_UNKNOWN'}),
          (
            200,
            {
              'suspension': {'suspended': true, 'room_id': null},
            },
          ),
        ]),
      );
      addTearDown(() async {
        store.clear();
        await client.dispose();
      });
      await expectLater(store.refresh(client), throwsA(anything));
      expect(store.isSuspended(client.userID), isFalse);

      // What an M_USER_SUSPENDED refusal does when /mine has not said so.
      store.refreshFor(client.userID);
      for (var i = 0; i < 20 && !store.isSuspended(client.userID); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(store.isSuspended(client.userID), isTrue);
    },
  );
}
