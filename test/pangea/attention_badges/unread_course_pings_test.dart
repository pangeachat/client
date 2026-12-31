import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import '../get_test_client.dart';

/// #10323 — the course's number counts its unread pings, one per pinged
/// session, so it equals what the learner can still go and join.
void main() {
  sqfliteFfiInit();

  late Client client;

  // sqflite's ':memory:' database is shared process-wide, so rows outlive a
  // client. Fresh room/event ids per test keep handleSync from deduping
  // against an earlier test's copy.
  var testCounter = 0;

  setUp(() async {
    client = await getTestClient();
    FakeMatrixApi.client = client;
    testCounter++;
  });
  tearDown(() async {
    await client.dispose();
  });

  MatrixEvent ping(String name, {required String session, required int day}) =>
      MatrixEvent(
        eventId: '\$$name$testCounter:example.com',
        type: EventTypes.Message,
        content: {
          'msgtype': MessageTypes.Text,
          'body': 'join my activity!',
          CoursePingConstants.coursePingRoomId: session,
          CoursePingConstants.coursePingActivityId: 'activity-1',
        },
        senderId: '@other:example.com',
        originServerTs: DateTime.utc(2026, 1, day),
      );

  Future<Room> syncCourse(List<MatrixEvent> events, {String? fullyRead}) async {
    final roomId = '!pings$testCounter:example.com';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'pings$testCounter',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(prevBatch: 'prev1', events: events),
              accountData: [
                if (fullyRead != null)
                  BasicEvent(
                    type: 'm.fully_read',
                    content: {'event_id': fullyRead},
                  ),
              ],
            ),
          },
        ),
      ),
    );
    return client.getRoomById(roomId)!;
  }

  test('pings for two sessions are two, newest first', () async {
    final room = await syncCourse([
      ping('a', session: '!a:example.com', day: 1),
      ping('b', session: '!b:example.com', day: 2),
    ]);

    final pings = await room.loadUnreadCoursePingEvents();

    expect(pings.map((p) => p.coursePingSessionRoomId), [
      '!b:example.com',
      '!a:example.com',
    ]);
    expect(
      (await room.loadUnreadCoursePingEvents()).firstOrNull?.eventId,
      pings.first.eventId,
    );
  });

  test('a second ping for the same session is still one', () async {
    final room = await syncCourse([
      ping('first', session: '!a:example.com', day: 1),
      ping('again', session: '!a:example.com', day: 2),
    ]);

    expect(await room.loadUnreadCoursePingEvents(), hasLength(1));
  });

  test('a ping at or before the read marker is not counted', () async {
    final room = await syncCourse([
      ping('old', session: '!a:example.com', day: 1),
      ping('read', session: '!b:example.com', day: 2),
      ping('new', session: '!c:example.com', day: 3),
    ], fullyRead: '\$read$testCounter:example.com');

    final pings = await room.loadUnreadCoursePingEvents();

    expect(pings.map((p) => p.coursePingSessionRoomId), ['!c:example.com']);
  });
}
