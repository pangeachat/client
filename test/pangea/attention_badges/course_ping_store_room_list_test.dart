import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../get_test_client.dart';

/// #8361 (Sentry CLIENT-DBW) — reading the pings awaits a timeline per course
/// space, and the SDK's sync handler mutates `client.rooms` **in place** across
/// those awaits (`rooms.insert` on a join, `rooms.removeAt` on a leave —
/// `Client._handleRooms`). Iterating a lazy `client.rooms.where(...)` view over
/// that list threw `Concurrent modification during iteration`, aborting the
/// read partway and leaving pings stale until the next clean pass.
///
/// The room list moving mid-read is correct SDK behaviour, so the store reads
/// a snapshot — these tests drive exactly the two mutations the sync path
/// performs and assert the read still completes.
void main() {
  late Client client;

  const userId = '@test:fakeServer.notExisting';

  setUp(() async {
    client = await getTestClient();
  });
  tearDown(() async {
    await client.dispose();
  });

  Event stateEvent(
    Room room, {
    required String type,
    required Map<String, dynamic> content,
    String stateKey = '',
  }) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: userId,
    eventId: '\$${type}_${room.id}_$stateKey',
    originServerTs: DateTime.utc(2026, 1, 1),
    room: room,
  );

  /// A joined course space — a space carrying a course plan, which is exactly
  /// what the ping read selects out of `client.rooms`.
  Room courseSpace(String id, {bool unloadable = false}) {
    final space = unloadable
        ? _UnloadableRoom(id: id, client: client)
        : Room(id: id, client: client, membership: Membership.join);
    space.setState(
      stateEvent(
        space,
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
      ),
    );
    space.setState(
      stateEvent(
        space,
        type: PangeaEventTypes.coursePlan,
        content: CoursePlanEvent(uuid: 'quest-$id', l2: 'de').toJson(),
      ),
    );
    client.rooms.add(space);
    return space;
  }

  /// Several spaces, so the scan suspends on a `getTimeline()` await with more
  /// of the collection still to walk — the window the sync handler writes into.
  void seedCourseSpaces() {
    for (var i = 0; i < 3; i++) {
      courseSpace('!course$i:fakeServer.notExisting');
    }
  }

  group('reading the pings survives client.rooms moving mid-read', () {
    test(
      'a course joined during the scan (the SDK sync-path rooms.insert)',
      () {
        seedCourseSpaces();
        // Not awaited: the scan is now suspended on its first getTimeline().
        final scan = CoursePingStore.of(client).refresh();
        courseSpace('!joinedMidScan:fakeServer.notExisting');

        expect(scan, completes);
      },
    );

    test(
      'a course left during the scan (the SDK sync-path rooms.removeAt)',
      () {
        seedCourseSpaces();
        final scan = CoursePingStore.of(client).refresh();
        client.rooms.removeLast();

        expect(scan, completes);
      },
    );

    test('a non-course room arriving during the scan — the list it walks is '
        'the whole of client.rooms, so any room update is a mutation', () {
      seedCourseSpaces();
      final scan = CoursePingStore.of(client).refresh();
      client.rooms.add(
        Room(
          id: '!chat:fakeServer.notExisting',
          client: client,
          membership: Membership.join,
        ),
      );

      expect(scan, completes);
    });
  });

  test('a space whose timeline will not load is reported once, and the scan '
      'still reads the other spaces', () async {
    ErrorHandler.resetReportedOnceKeysForTest();
    addTearDown(ErrorHandler.resetReportedOnceKeysForTest);
    seedCourseSpaces();
    courseSpace('!unloadable:fakeServer.notExisting', unloadable: true);
    await CoursePingStore.of(client).refresh();
    await CoursePingStore.of(client).refresh();

    expect(
      ErrorHandler.reportedOnceKeysForTest
          .where((k) => k.startsWith('course-ping-read-'))
          .toList(),
      ['course-ping-read-!unloadable:fakeServer.notExisting'],
    );
  });
}

/// A course space whose timeline read fails, as a broken local store would.
class _UnloadableRoom extends Room {
  _UnloadableRoom({required super.id, required super.client})
    : super(membership: Membership.join);

  @override
  Future<Timeline> getTimeline({
    void Function(int index)? onChange,
    void Function(int index)? onRemove,
    void Function(int insertID)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    String? eventContextId,
    int? limit = Room.defaultHistoryCount,
  }) => throw StateError('timeline unavailable');
}
