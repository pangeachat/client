import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import '../get_test_client.dart';

/// #8610 — a learner's own course ping must not notify them. Every mark of a
/// ping comes from the ping store, which reads through
/// [loadUnreadCoursePingEvents], so the sender filter there is what keeps a
/// host's own ping off their own surfaces while a coursemate's still shows.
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

  MatrixEvent ping({
    required String senderId,
    required String eventId,
    required DateTime ts,
  }) => MatrixEvent(
    eventId: eventId,
    type: EventTypes.Message,
    content: {
      'msgtype': MessageTypes.Text,
      'body': 'join my activity!',
      CoursePingConstants.coursePingRoomId: '!session:example.com',
      CoursePingConstants.coursePingActivityId: 'activity-1',
    },
    senderId: senderId,
    originServerTs: ts,
  );

  /// Builds a joined room through a sync so it has a real timeline.
  Future<Room> syncRoomWithPings(List<MatrixEvent> events) async {
    final roomId = '!course$testCounter:example.com';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'batch$testCounter',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(prevBatch: 'prev1', events: events),
            ),
          },
        ),
      ),
    );
    return client.getRoomById(roomId)!;
  }

  group('unread course pings: sender filter (#8610)', () {
    test('the sender\'s own ping does not notify them', () async {
      final room = await syncRoomWithPings([
        ping(
          senderId: client.userID!,
          eventId: '\$own$testCounter:example.com',
          ts: DateTime.utc(2026, 1, 2),
        ),
      ]);

      expect((await room.loadUnreadCoursePingEvents()).firstOrNull, isNull);
    });

    test('a coursemate\'s ping still notifies', () async {
      final room = await syncRoomWithPings([
        ping(
          senderId: '@other:example.com',
          eventId: '\$other$testCounter:example.com',
          ts: DateTime.utc(2026, 1, 2),
        ),
      ]);

      final event = (await room.loadUnreadCoursePingEvents()).firstOrNull;
      expect(event?.senderId, '@other:example.com');
    });

    test('an own ping newer than a coursemate\'s does not mask it', () async {
      final otherEventId = '\$other$testCounter:example.com';
      final room = await syncRoomWithPings([
        ping(
          senderId: '@other:example.com',
          eventId: otherEventId,
          ts: DateTime.utc(2026, 1, 1),
        ),
        ping(
          senderId: client.userID!,
          eventId: '\$own$testCounter:example.com',
          ts: DateTime.utc(2026, 1, 2),
        ),
      ]);

      final event = (await room.loadUnreadCoursePingEvents()).firstOrNull;
      expect(event?.eventId, otherEventId);
    });
  });

  test('a failed timeline read throws, for the store to report', () async {
    final room = _TimelineFailsRoom(
      id: '!failing$testCounter:example.com',
      client: client,
    );

    // A read that failed is not "no unread ping": [CoursePingStore] reports
    // it and keeps what it had.
    await expectLater(room.loadUnreadCoursePingEvents(), throwsA(anything));
  });
}

/// A room whose timeline cannot be read, as when the local store fails.
class _TimelineFailsRoom extends Room {
  _TimelineFailsRoom({required super.id, required super.client});

  @override
  Future<Timeline> getTimeline({
    void Function(int index)? onChange,
    void Function(int index)? onRemove,
    void Function(int insertID)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    String? eventContextId,
    int? limit = Room.defaultHistoryCount,
  }) => Future.error(StateError('timeline unavailable'));
}
