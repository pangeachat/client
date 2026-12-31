import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import '../get_test_client.dart';
import 'course_ping_test_utils.dart';

/// #10326 — a ping waits until the learner acts on it or its session has no
/// seat left to take, and not merely until the course page is opened
/// (attention-badges.instructions.md, "When a badge clears").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Client client;
  late CoursePingStore store;
  late FakeSessionPreviews sessions;
  void onChange() {}

  // sqflite's ':memory:' database is shared process-wide, so rows outlive a
  // client. Fresh ids per test keep one test's pings out of the next.
  late _CountedRequests requests;
  var testCounter = 0;
  String id(String name) => '$name$testCounter:example.com';

  setUpAll(() async {
    // A session's seats leave the bot out by its name from the environment,
    // read through a GetStorage box, which needs path_provider.
    dotenv.testLoad(fileInput: 'BOT_NAME=$pingBot');
    final tempDir = await Directory.systemTemp.createTemp('course_ping_store');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
  });

  setUp(() async {
    requests = _CountedRequests(FakeMatrixApi());
    client = await getTestClient(httpClient: requests);
    FakeMatrixApi.client = client;
    store = CoursePingStore.of(client);
    sessions = FakeSessionPreviews();
    testCounter++;
  });
  tearDown(() async {
    store.removeListener(onChange);
    // Let a read still running finish before the database closes.
    await store.refresh();
    DiscoveredSessionsCache.instance.clear();
    await client.dispose();
  });

  Future<void> sync(String courseId, JoinedRoomUpdate update) async {
    final syncUpdate = SyncUpdate(
      nextBatch: 'batch${update.hashCode}',
      rooms: RoomsUpdate(join: {courseId: update}),
    );
    await client.handleSync(syncUpdate);
    client.onSync.add(syncUpdate);
    await Future<void>.delayed(Duration.zero);
    await store.refresh();
  }

  /// A joined course holding [pings], watched by the store.
  Future<String> courseWith(List<MatrixEvent> pings) async {
    final courseId = id('!course');
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'course$testCounter',
        rooms: RoomsUpdate(
          join: {
            courseId: JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  eventId: id('\$create'),
                  type: EventTypes.RoomCreate,
                  content: {'type': RoomCreationTypes.mSpace},
                  senderId: pingHost,
                  stateKey: '',
                  originServerTs: DateTime.utc(2026),
                ),
              ],
              timeline: TimelineUpdate(prevBatch: 'prev', events: pings),
            ),
          },
        ),
      ),
    );
    store.addListener(onChange);
    await store.refresh();
    return courseId;
  }

  /// The event the course's read marker was last moved to, or null.
  Future<String?> markedRead(String courseId) async {
    // The marker is moved without the caller waiting on it.
    await pumpEventQueue();
    final calls = FakeMatrixApi
        .calledEndpoints['/client/v3/rooms/${Uri.encodeComponent(courseId)}/read_markers'];
    if (calls == null || calls.isEmpty) return null;
    final body = calls.last;
    final json = body is String ? jsonDecode(body) : body;
    return (json as Map)['m.fully_read'] as String?;
  }

  /// The seat check the store runs on its own timer.
  Future<void> nextSeatCheck() async {
    await Future<void>.delayed(
      CoursePingStore.seatCheckInterval + const Duration(milliseconds: 50),
    );
    await store.refresh();
  }

  void shortSeatChecks() {
    CoursePingStore.seatCheckInterval = const Duration(milliseconds: 50);
    addTearDown(
      () => CoursePingStore.seatCheckInterval = const Duration(minutes: 1),
    );
  }

  test('a ping for a session with a seat waits, and nothing marks it '
      'read', () async {
    sessions.previews[id('!a')] = sessionPreview();
    final course = await courseWith([
      pingEvent(id('\$a'), session: id('!a'), day: 2),
    ]);

    expect(store.countOf(course), 1);
    expect(store.pingOf(course)?.sessionRoomId, id('!a'));
    expect(store.pingedActivityIds, {'activity-1'});
    expect(await markedRead(course), isNull);
  });

  test('a learner\'s own ping never waits for them', () async {
    sessions.previews[id('!a')] = sessionPreview();
    final course = await courseWith([
      pingEvent(
        id('\$own'),
        session: id('!a'),
        day: 2,
        senderId: client.userID!,
      ),
    ]);

    expect(store.countOf(course), 0);
    expect(store.pingedActivityIds, isEmpty);
  });

  group('acting on a ping', () {
    test('clears it and moves the read marker to it', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      final acted = await store.actOn('activity-1', courseId: course);

      expect(acted?.sessionRoomId, id('!a'));
      expect(store.countOf(course), 0);
      expect(store.pingedActivityIds, isEmpty);
      expect(await markedRead(course), id('\$a'));
    });

    test('clears the older pings of the course too, and leaves a newer '
        'one', () async {
      for (final session in ['!old', '!mid', '!new']) {
        sessions.previews[id(session)] = sessionPreview();
      }
      final course = await courseWith([
        pingEvent(id('\$old'), session: id('!old'), day: 2, activityId: 'old'),
        pingEvent(id('\$mid'), session: id('!mid'), day: 3, activityId: 'mid'),
        pingEvent(id('\$new'), session: id('!new'), day: 4, activityId: 'new'),
      ]);
      expect(store.countOf(course), 3);

      await store.actOn('mid', courseId: course);

      expect(store.countOf(course), 1);
      expect(store.pingOf(course)?.activityId, 'new');
      expect(await markedRead(course), id('\$mid'));
    });

    test('stays cleared when the course is read again before the marker '
        'comes back', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      await store.actOn('activity-1', courseId: course);

      // Something else in the course, with the marker's echo still out.
      await sync(course, JoinedRoomUpdate());

      expect(store.countOf(course), 0);
    });

    test('opening another activity leaves the ping', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      expect(await store.actOn('another', courseId: course), isNull);

      expect(store.countOf(course), 1);
      expect(await markedRead(course), isNull);
    });

    test('with no course named, acts on the activity\'s ping wherever it '
        'is', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      await store.actOn('activity-1');

      expect(store.countOf(course), 0);
    });

    test('while the pings are still being read, waits for them', () async {
      final course = await courseWith([]);
      final answer = Completer<void>();
      sessions
        ..previews[id('!a')] = sessionPreview()
        ..holdUntil = answer.future;
      final update = JoinedRoomUpdate(
        timeline: TimelineUpdate(
          events: [pingEvent(id('\$a'), session: id('!a'), day: 2)],
        ),
      );
      final syncUpdate = SyncUpdate(
        nextBatch: 'late',
        rooms: RoomsUpdate(join: {course: update}),
      );
      await client.handleSync(syncUpdate);
      client.onSync.add(syncUpdate);
      await Future<void>.delayed(Duration.zero);
      unawaited(store.refresh());

      // The learner opens the activity before the read has finished.
      final acting = store.actOn('activity-1', courseId: course);
      answer.complete();

      expect((await acting)?.sessionRoomId, id('!a'));
      expect(store.countOf(course), 0);
      expect(await markedRead(course), id('\$a'));
    });

    test('a ping read after its session was opened is acted on, as when a '
        'push is tapped before its message syncs', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([]);

      expect(
        await store.actOn(
          'activity-1',
          courseId: course,
          sessionRoomId: id('!a'),
        ),
        isNull,
      );
      await sync(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [pingEvent(id('\$a'), session: id('!a'), day: 2)],
          ),
        ),
      );

      expect(store.countOf(course), 0);
      expect(await markedRead(course), id('\$a'));
    });

    test('a ping sent after its session was opened is a new one: it waits, '
        'and so do the older pings', () async {
      sessions
        ..previews[id('!a')] = sessionPreview()
        ..previews[id('!old')] = sessionPreview(activityId: 'activity-2');
      final course = await courseWith([
        pingEvent(
          id('\$old'),
          session: id('!old'),
          day: 2,
          activityId: 'activity-2',
        ),
      ]);

      // The learner opens the session from the join list, with no ping yet.
      await store.actOn(
        'activity-1',
        courseId: course,
        sessionRoomId: id('!a'),
      );
      await sync(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              pingEvent(
                id('\$a'),
                session: id('!a'),
                day: 0,
                sentAt: DateTime.now().add(const Duration(minutes: 1)),
              ),
            ],
          ),
        ),
      );

      expect(store.countOf(course), 2);
      expect(await markedRead(course), isNull);
    });

    test('acts at once on a ping it knows, without waiting for a read under '
        'way', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      // Another session's seats are being asked for, and not answered.
      final answer = Completer<void>();
      sessions
        ..previews[id('!b')] = sessionPreview(activityId: 'activity-2')
        ..holdUntil = answer.future;
      final update = JoinedRoomUpdate(
        timeline: TimelineUpdate(
          events: [
            pingEvent(
              id('\$b'),
              session: id('!b'),
              day: 3,
              activityId: 'activity-2',
            ),
          ],
        ),
      );
      final syncUpdate = SyncUpdate(
        nextBatch: 'held',
        rooms: RoomsUpdate(join: {course: update}),
      );
      await client.handleSync(syncUpdate);
      client.onSync.add(syncUpdate);
      await Future<void>.delayed(Duration.zero);
      unawaited(store.refresh());
      await pumpEventQueue();

      final acting = store.actOn('activity-1', courseId: course);
      await pumpEventQueue();
      expect(store.countOf(course), 0);
      expect(await markedRead(course), id('\$a'));

      answer.complete();
      await acting;
      expect(store.pingOf(course)?.sessionRoomId, id('!b'));
    });

    test('acted on by a Catch up row, then asked for by the page it opens: '
        'the page still gets the ping', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      final row = await store.actOn('activity-1', courseId: course);
      final page = await store.actOn(
        'activity-1',
        courseId: course,
        sessionRoomId: id('!a'),
      );

      expect(row?.sessionRoomId, id('!a'));
      expect(page?.sessionRoomId, id('!a'));
      expect(await store.actOn('activity-1', courseId: id('!another')), isNull);
    });

    test('a ping whose own push was tapped is acted on when read, however '
        'slow the device clock', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([]);

      await store.actOn(
        'activity-1',
        courseId: course,
        sessionRoomId: id('!a'),
        pingEventId: id('\$a'),
      );
      await sync(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              pingEvent(
                id('\$a'),
                session: id('!a'),
                day: 0,
                sentAt: DateTime.now().add(const Duration(minutes: 5)),
              ),
            ],
          ),
        ),
      );

      expect(store.countOf(course), 0);
      expect(await markedRead(course), id('\$a'));
    });

    test('a ping long after its session was opened waits', () async {
      CoursePingStore.openedSessionWindow = Duration.zero;
      addTearDown(
        () => CoursePingStore.openedSessionWindow = const Duration(minutes: 2),
      );
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([]);

      await store.actOn(
        'activity-1',
        courseId: course,
        sessionRoomId: id('!a'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await sync(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [pingEvent(id('\$a'), session: id('!a'), day: 2)],
          ),
        ),
      );

      expect(store.countOf(course), 1);
      expect(await markedRead(course), isNull);
    });

    test('a ping already hidden is not acted on, so an older ping that '
        'still waits is kept', () async {
      sessions
        ..previews[id('!old')] = sessionPreview(activityId: 'activity-2')
        ..previews[id('!full')] = sessionPreview(secondSeat: '@ana:x');
      final course = await courseWith([
        pingEvent(
          id('\$old'),
          session: id('!old'),
          day: 2,
          activityId: 'activity-2',
        ),
        pingEvent(id('\$full'), session: id('!full'), day: 3),
      ]);
      expect(store.countOf(course), 1);

      expect(await store.actOn('activity-1', courseId: course), isNull);

      expect(store.pingOf(course)?.sessionRoomId, id('!old'));
      expect(await markedRead(course), isNull);
    });

    test('does not notify in the turn it is called in, since a page calls '
        'it while it is being built', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      var notified = 0;
      void count() => notified++;
      store.addListener(count);
      addTearDown(() => store.removeListener(count));

      final acting = store.actOn('activity-1', courseId: course);
      expect(notified, 0);
      await acting;
      expect(notified, 1);
    });
  });

  group('a session with no seat left', () {
    test('filled by people: its ping clears without the learner '
        'acting', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      expect(store.countOf(course), 1);

      sessions.previews[id('!a')] = sessionPreview(secondSeat: '@ana:x');
      await nextSeatCheck();

      expect(store.countOf(course), 0);
      expect(store.pingedActivityIds, isEmpty);
      expect(await markedRead(course), id('\$a'));
    });

    test('the bot took the last seat: its ping clears', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      sessions.previews[id('!a')] = sessionPreview(secondSeat: pingBot);
      await nextSeatCheck();

      expect(store.countOf(course), 0);
    });

    test('the session is gone: its ping never shows, and clears once a '
        'second answer leaves it out', () async {
      shortSeatChecks();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!gone'), day: 2),
      ]);

      // One answer can leave a room out when the server fails to read it.
      expect(store.countOf(course), 0);
      expect(await markedRead(course), isNull);
      final requests = sessions.requests;
      await sync(course, JoinedRoomUpdate());
      expect(sessions.requests, requests, reason: 'not asked at each sync');

      await nextSeatCheck();
      expect(store.countOf(course), 0);
      expect(await markedRead(course), id('\$a'));
    });

    test('a preview that names no member is the server failing to read the '
        'room: the ping is kept and asked for again', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = RoomSummaryResponse(
        membershipSummary: const {},
        activityId: 'activity-1',
      );
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      expect(store.countOf(course), 0);
      expect(await markedRead(course), isNull);
      final requests = sessions.requests;
      await sync(course, JoinedRoomUpdate());
      expect(sessions.requests, requests, reason: 'not asked at each sync');

      // It does not hold up another session's new ping.
      sessions.previews[id('!b')] = sessionPreview(activityId: 'activity-2');
      await sync(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              pingEvent(
                id('\$b'),
                session: id('!b'),
                day: 3,
                activityId: 'activity-2',
              ),
            ],
          ),
        ),
      );
      expect(store.pingOf(course)?.sessionRoomId, id('!b'));

      sessions.previews[id('!a')] = sessionPreview();
      await nextSeatCheck();

      expect(store.countOf(course), 2);
      expect(await markedRead(course), isNull);
    });

    test(
      'closed to new members, it still has a seat for its invitee',
      () async {
        sessions.previews[id('!a')] = sessionPreview()
          ..closedToNewMembers = true;
        sessions.previews[id('!b')] = sessionPreview()
          ..closedToNewMembers = true;
        client.rooms.add(
          Room(id: id('!a'), client: client, membership: Membership.invite),
        );
        final course = await courseWith([
          pingEvent(id('\$a'), session: id('!a'), day: 2),
          pingEvent(id('\$b'), session: id('!b'), day: 3),
        ]);

        expect(store.countOf(course), 1);
        expect(store.pingOf(course)?.sessionRoomId, id('!a'));
      },
    );

    test('is found while the account keeps syncing', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      expect(store.countOf(course), 1);

      // Syncs closer together than the seat check must not keep putting it
      // off.
      sessions.previews[id('!a')] = sessionPreview(secondSeat: '@ana:x');
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await sync(course, JoinedRoomUpdate());
      }

      expect(store.countOf(course), 0);
    });

    test('a plan not yet loaded is not a full session', () async {
      sessions.previews[id('!a')] = sessionPreview(planLoaded: false);
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      expect(store.countOf(course), 1);
    });

    test('a seat that reopens does not bring the ping back', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = sessionPreview(secondSeat: '@ana:x');
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      expect(store.countOf(course), 0);

      sessions.previews[id('!a')] = sessionPreview();
      await sync(course, JoinedRoomUpdate());

      expect(store.countOf(course), 0);
    });

    test('an older ping that still waits keeps the read marker behind '
        'it', () async {
      sessions.previews[id('!open')] = sessionPreview();
      sessions.previews[id('!full')] = sessionPreview(secondSeat: '@ana:x');
      final course = await courseWith([
        pingEvent(id('\$open'), session: id('!open'), day: 2),
        pingEvent(id('\$full'), session: id('!full'), day: 3),
      ]);

      // The full session's ping is hidden; moving the marker to it would
      // clear the older one, which still has a seat.
      expect(store.countOf(course), 1);
      expect(store.pingOf(course)?.sessionRoomId, id('!open'));
      expect(await markedRead(course), isNull);
    });

    test('the map\'s discovery pass, finding the session full, clears the '
        'ping with no request', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      final requests = sessions.requests;

      DiscoveredSessionsCache.instance.replaceAll({
        'activity-1': {id('!a'): sessionPreview(secondSeat: '@ana:x')},
      });

      expect(store.countOf(course), 0);
      expect(sessions.requests, requests);
    });
  });

  group('a request the server refuses', () {
    test('a refused marker move is tried again at the next seat check, not '
        'at each sync', () async {
      shortSeatChecks();
      requests.refuseMarkerMoves = true;
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      await store.actOn('activity-1', courseId: course);
      await pumpEventQueue();
      expect(store.countOf(course), 0, reason: 'cleared on this device');
      expect(requests.markerMoves, 1);
      for (var i = 0; i < 3; i++) {
        await sync(course, JoinedRoomUpdate());
      }
      expect(requests.markerMoves, 1);

      requests.refuseMarkerMoves = false;
      await nextSeatCheck();

      expect(await markedRead(course), id('\$a'));
      expect(requests.markerMoves, 2);
    });

    test('a course that fails to read is read again at the next seat check, '
        'not at each sync', () async {
      shortSeatChecks();
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);

      // The read marker names an event the device does not hold and the
      // fake server cannot give.
      await sync(
        course,
        JoinedRoomUpdate(
          accountData: [
            BasicEvent(
              type: 'm.fully_read',
              content: {'event_id': id('\$notOnDevice')},
            ),
          ],
        ),
      );
      expect(store.countOf(course), 1, reason: 'kept as it was');
      final reads = requests.eventReads;
      expect(reads, greaterThan(0));

      // Something changes elsewhere on the account.
      await sync(id('!elsewhere'), JoinedRoomUpdate());
      expect(requests.eventReads, reads);

      await nextSeatCheck();
      expect(requests.eventReads, greaterThan(reads));
    });
  });

  group('seats are asked for', () {
    test('once per new ping, and not again at each sync', () async {
      sessions.previews[id('!a')] = sessionPreview();
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      final requests = sessions.requests;

      await sync(course, JoinedRoomUpdate());
      await sync(course, JoinedRoomUpdate());

      expect(sessions.requests, requests);
    });

    test('a request that fails hides the ping until one answers', () async {
      shortSeatChecks();
      sessions
        ..previews[id('!a')] = sessionPreview()
        ..failWith = Exception('refused');
      final course = await courseWith([
        pingEvent(id('\$a'), session: id('!a'), day: 2),
      ]);
      expect(store.countOf(course), 0);
      expect(await markedRead(course), isNull);

      // A sync does not ask a refusing server again.
      final requests = sessions.requests;
      await sync(course, JoinedRoomUpdate());
      expect(sessions.requests, requests);

      sessions.failWith = null;
      await nextSeatCheck();
      expect(store.countOf(course), 1);
    });
  });

  test('a ping that arrives while watching shows once its seats are '
      'known', () async {
    final course = await courseWith([]);
    expect(store.countOf(course), 0);

    sessions.previews[id('!a')] = sessionPreview();
    await sync(
      course,
      JoinedRoomUpdate(
        timeline: TimelineUpdate(
          events: [pingEvent(id('\$a'), session: id('!a'), day: 2)],
        ),
      ),
    );

    expect(store.countOf(course), 1);
  });

  test('a marker moved on another device clears the ping here', () async {
    sessions.previews[id('!a')] = sessionPreview();
    final course = await courseWith([
      pingEvent(id('\$a'), session: id('!a'), day: 2),
    ]);

    await sync(
      course,
      JoinedRoomUpdate(
        accountData: [
          BasicEvent(type: 'm.fully_read', content: {'event_id': id('\$a')}),
        ],
      ),
    );

    expect(store.countOf(course), 0);
  });
}

/// Counts the requests a test asks about, and refuses read marker moves
/// while told to.
class _CountedRequests extends http.BaseClient {
  _CountedRequests(this._inner);

  final http.Client _inner;
  bool refuseMarkerMoves = false;
  int markerMoves = 0;
  int eventReads = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.contains('/event/')) eventReads++;
    if (path.endsWith('/read_markers')) {
      markerMoves++;
      if (refuseMarkerMoves) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode('{"errcode":"M_UNKNOWN","error":"refused"}'),
          ),
          500,
        );
      }
      // The fake server records the move but has no answer for it.
      await _inner.send(request);
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
    }
    return _inner.send(request);
  }
}
