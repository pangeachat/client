import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:badges/badges.dart' as b;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/attention_badges/course_number_badge.dart';
import 'package:fluffychat/features/attention_badges/course_number_store.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';
import 'course_ping_test_utils.dart';

/// #10323 — a course's picture carries one number: what waits in that course.
/// Which pings are unread is covered in `unread_course_pings_test.dart`; here,
/// the sum, that it follows the account's updates, and the badge.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Client client;
  late CourseNumberStore store;
  var notified = 0;
  void onChange() => notified++;

  const teacherId = '@teacher:fakeServer.notExisting';

  // sqflite's ':memory:' database is shared process-wide, so rows outlive a
  // client. Fresh event ids per test keep handleSync from deduping against an
  // earlier test's copy.
  var testCounter = 0;

  setUpAll(() async {
    // Who counts as a course admin leaves the bot out, by its name from the
    // environment; initialize dotenv inline so no real `.env` is needed. The
    // name is read through a GetStorage box, which needs path_provider.
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    final tempDir = await Directory.systemTemp.createTemp('course_number');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
  });

  setUp(() async {
    client = await getTestClient();
    FakeMatrixApi.client = client;
    store = CourseNumberStore.of(client);
    // Which pings wait is covered in `course_ping_store_test.dart`; here
    // every pinged session has a seat.
    FakeSessionPreviews(allOpen: true);
    notified = 0;
    testCounter++;
  });
  tearDown(() async {
    store.removeListener(onChange);
    // Let a read still running finish before the database closes.
    await CoursePingStore.of(client).refresh();
    await store.refresh();
    await client.dispose();
  });

  /// Starts the store watching, and waits for its first read.
  Future<void> watch() async {
    store.addListener(onChange);
    await CoursePingStore.of(client).refresh();
    await store.refresh();
  }

  StrippedStateEvent state(
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
    String? senderId,
  }) => StrippedStateEvent(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: senderId ?? client.userID!,
  );

  /// A course with [teacherId] as an admin beside the viewer.
  Room course(
    String id, {
    Membership membership = Membership.join,
    int ownPowerLevel = 0,
    List<String> knocking = const [],
  }) {
    final room = Room(id: id, client: client, membership: membership);
    room.setState(
      state(EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
    );
    room.setState(
      state(EventTypes.RoomPowerLevels, {
        ...RoomDefaults.defaultPowerLevelsContent(),
        'users': {
          client.userID!: ownPowerLevel,
          teacherId: SpaceConstants.powerLevelOfAdmin,
        },
      }),
    );
    for (final userId in knocking) {
      room.setState(
        state(
          EventTypes.RoomMember,
          {'membership': 'knock'},
          stateKey: userId,
          senderId: userId,
        ),
      );
    }
    client.rooms.add(room);
    return room;
  }

  /// One of the viewer's analytics rooms, with [teacherId]'s request for
  /// [course] on its record.
  void analyticsRoomAskedFor(Room course, String id) {
    final room = Room(id: id, client: client, membership: Membership.join);
    room.setState(
      state(EventTypes.RoomCreate, {
        'type': PangeaRoomTypes.analytics,
        'creator': client.userID,
      }),
    );
    room.setState(
      state(PangeaEventTypes.courseShare, {
        'asked': [teacherId],
      }, stateKey: course.id),
    );
    client.rooms.add(room);
  }

  /// A coursemate's ping for [session] arrives in [course], as a sync brings
  /// it.
  Future<void> pingArrives(Room course, String session, {required int day}) =>
      syncAndRefresh(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              MatrixEvent(
                eventId: '\$ping$day-$testCounter:example.com',
                type: EventTypes.Message,
                content: {
                  'msgtype': MessageTypes.Text,
                  'body': 'join my activity!',
                  CoursePingConstants.coursePingRoomId: session,
                  CoursePingConstants.coursePingActivityId: 'activity-1',
                },
                senderId: '@other:example.com',
                originServerTs: DateTime.utc(2026, 1, day),
              ),
            ],
          ),
        ),
      );

  test('a course with nothing waiting has no number', () async {
    final quiet = course('!quiet$testCounter:x');
    await watch();

    expect(store.numberOf(quiet), 0);
  });

  test('an invitation to the course is 1', () async {
    final invited = course(
      '!invited$testCounter:x',
      membership: Membership.invite,
    );
    await watch();

    expect(store.numberOf(invited), 1);
  });

  test('each person asking to join counts, for an admin only', () async {
    const knocking = ['@a:x', '@b:x'];
    final admin = course(
      '!admin$testCounter:x',
      ownPowerLevel: SpaceConstants.powerLevelOfAdmin,
      knocking: knocking,
    );
    final member = course('!member$testCounter:x', knocking: knocking);
    await watch();

    expect(store.numberOf(admin), 2);
    expect(store.numberOf(member), 0);
  });

  test('an admin asking for analytics counts once, for their course', () async {
    final asked = course('!asked$testCounter:x');
    final other = course('!other$testCounter:x');
    analyticsRoomAskedFor(asked, '!analyticsEs$testCounter:x');
    analyticsRoomAskedFor(asked, '!analyticsFr$testCounter:x');
    await watch();

    expect(store.numberOf(asked), 1);
    expect(store.numberOf(other), 0);
  });

  test('a ping and an analytics request in one course make 2', () async {
    final busy = course('!busy$testCounter:x');
    analyticsRoomAskedFor(busy, '!analytics$testCounter:x');
    await watch();
    expect(store.numberOf(busy), 1);

    await pingArrives(busy, '!session:x', day: 2);

    expect(store.numberOf(busy), 2);
    expect(notified, greaterThan(0), reason: 'the badges rebuild');
  });

  test('pings for two sessions count 2; a repeat for one does not', () async {
    final pinged = course('!pinged$testCounter:x');
    await watch();

    await pingArrives(pinged, '!a:x', day: 2);
    await pingArrives(pinged, '!a:x', day: 3);
    expect(store.numberOf(pinged), 1);

    await pingArrives(pinged, '!b:x', day: 4);
    expect(store.numberOf(pinged), 2);
  });

  test('a read ping leaves the number', () async {
    final pinged = course('!read$testCounter:x');
    await watch();
    await pingArrives(pinged, '!a:x', day: 2);
    expect(store.numberOf(pinged), 1);

    await syncAndRefresh(
      pinged,
      JoinedRoomUpdate(
        accountData: [
          BasicEvent(
            type: 'm.fully_read',
            content: {'event_id': '\$ping2-$testCounter:example.com'},
          ),
        ],
      ),
    );

    expect(store.numberOf(pinged), 0);
  });

  test('a room that fails to load leaves the other numbers alone', () async {
    final pinged = course('!beside$testCounter:x');
    // An analytics room whose member list is not all in memory: the fake
    // server has no answer for it, so its load throws.
    client.rooms.add(
      Room(
        id: '!broken$testCounter:x',
        client: client,
        membership: Membership.join,
        summary: RoomSummary.fromJson({'m.joined_member_count': 3}),
      )..setState(
        state(EventTypes.RoomCreate, {
          'type': PangeaRoomTypes.analytics,
          'creator': client.userID,
        }),
      ),
    );
    await watch();

    await pingArrives(pinged, '!a:x', day: 2);

    expect(store.numberOf(pinged), 1);
  });

  group('a course as the device stores it', () {
    MatrixEvent stored(
      String id,
      String type,
      Map<String, Object?> content, {
      String? stateKey,
      String? senderId,
      int day = 1,
    }) => MatrixEvent(
      eventId: '\$$id$testCounter:x',
      type: type,
      content: content,
      stateKey: stateKey,
      senderId: senderId ?? client.userID!,
      originServerTs: DateTime.utc(2026, 1, day),
    );

    Map<String, Object?> powerLevels(int own) => {
      'users': {client.userID!: own},
    };

    /// A course of one member, its admin, with a request to join that is in
    /// the stored state and not among the recent messages.
    Future<Room> storedCourseWithRequest() async {
      final id = '!stored$testCounter:x';
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'stored$testCounter',
          rooms: RoomsUpdate(
            join: {
              id: JoinedRoomUpdate(
                summary: RoomSummary.fromJson({
                  'm.joined_member_count': 1,
                  'm.invited_member_count': 0,
                }),
                state: [
                  stored('create', EventTypes.RoomCreate, {
                    'type': RoomCreationTypes.mSpace,
                  }, stateKey: ''),
                  stored(
                    'power',
                    EventTypes.RoomPowerLevels,
                    powerLevels(SpaceConstants.powerLevelOfAdmin),
                    stateKey: '',
                  ),
                  stored('me', EventTypes.RoomMember, {
                    'membership': 'join',
                  }, stateKey: client.userID!),
                  stored(
                    'knock',
                    EventTypes.RoomMember,
                    {'membership': 'knock'},
                    stateKey: '@asking:x.org',
                    senderId: '@asking:x.org',
                  ),
                ],
                timeline: TimelineUpdate(
                  events: [
                    stored('hi', EventTypes.Message, {
                      'msgtype': MessageTypes.Text,
                      'body': 'hi',
                    }),
                  ],
                ),
              ),
            },
          ),
        ),
      );
      return client.getRoomById(id)!;
    }

    test('a stored request to join is counted in a small course', () async {
      final course = await storedCourseWithRequest();
      await watch();

      expect(store.numberOf(course), 1);
    });

    test('an admin who loses the role loses the requests', () async {
      final course = await storedCourseWithRequest();
      await watch();
      expect(store.numberOf(course), 1);

      await syncAndRefresh(
        course,
        JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              stored(
                'demoted',
                EventTypes.RoomPowerLevels,
                powerLevels(0),
                stateKey: '',
                day: 2,
              ),
            ],
          ),
        ),
      );

      expect(store.numberOf(course), 0);
    });
  });

  test('a ping read that fails keeps the number it had', () async {
    final pinged = course('!unreadable$testCounter:x');
    await watch();
    await pingArrives(pinged, '!a:x', day: 2);
    expect(store.numberOf(pinged), 1);

    // The read marker names an event the device does not hold and the fake
    // server cannot give.
    await syncAndRefresh(
      pinged,
      JoinedRoomUpdate(
        accountData: [
          BasicEvent(
            type: 'm.fully_read',
            content: {'event_id': '\$notOnDevice$testCounter:x'},
          ),
        ],
      ),
    );

    expect(store.numberOf(pinged), 1);

    // Something new in the course is read at once, delay or not: here the
    // marker moves to the ping itself.
    await syncAndRefresh(
      pinged,
      JoinedRoomUpdate(
        accountData: [
          BasicEvent(
            type: 'm.fully_read',
            content: {'event_id': '\$ping2-$testCounter:example.com'},
          ),
        ],
      ),
    );

    expect(store.numberOf(pinged), 0);
  });

  test('an older request, stored as a knock on a small analytics room, '
      'is counted', () async {
    final courseId = '!knockedFor$testCounter:x';
    final analyticsId = '!knockedOn$testCounter:x';
    MatrixEvent stored(
      String id,
      String type,
      Map<String, Object?> content, {
      String? stateKey,
      String? senderId,
    }) => MatrixEvent(
      eventId: '\$$id$testCounter:x',
      type: type,
      content: content,
      stateKey: stateKey,
      senderId: senderId ?? client.userID!,
      originServerTs: DateTime.utc(2026),
    );
    Future<void> sync(String roomId, JoinedRoomUpdate update) =>
        client.handleSync(
          SyncUpdate(
            nextBatch: 'knocked$roomId',
            rooms: RoomsUpdate(join: {roomId: update}),
          ),
        );
    await sync(
      courseId,
      JoinedRoomUpdate(
        state: [
          stored('courseCreate', EventTypes.RoomCreate, {
            'type': RoomCreationTypes.mSpace,
          }, stateKey: ''),
        ],
      ),
    );
    await sync(
      analyticsId,
      JoinedRoomUpdate(
        summary: RoomSummary.fromJson({
          'm.joined_member_count': 1,
          'm.invited_member_count': 0,
        }),
        state: [
          stored('analyticsCreate', EventTypes.RoomCreate, {
            'type': PangeaRoomTypes.analytics,
            'creator': client.userID,
          }, stateKey: ''),
          stored('analyticsMe', EventTypes.RoomMember, {
            'membership': 'join',
          }, stateKey: client.userID!),
          stored(
            'analyticsKnock',
            EventTypes.RoomMember,
            {'membership': 'knock', 'reason': courseId},
            stateKey: '@t:x.org',
            senderId: '@t:x.org',
          ),
        ],
        timeline: TimelineUpdate(
          events: [
            stored('analyticsUpload', 'pangea.construct', {'x': 1}),
          ],
        ),
      ),
    );
    // Reading the room's messages brings the learner's own member into
    // memory: the SDK then takes the list of one for whole.
    await client.getRoomById(analyticsId)!.getTimeline();

    await watch();

    expect(store.numberOf(client.getRoomById(courseId)!), 1);
  });

  test('a room whose load failed is read again after the delay', () async {
    CourseNumberStore.retryDelay = const Duration(milliseconds: 50);
    addTearDown(
      () => CourseNumberStore.retryDelay = const Duration(seconds: 30),
    );
    final brokenId = '!retried$testCounter:x';
    client.rooms.add(
      Room(
        id: brokenId,
        client: client,
        membership: Membership.join,
        summary: RoomSummary.fromJson({'m.joined_member_count': 3}),
      )..setState(
        state(EventTypes.RoomCreate, {
          'type': PangeaRoomTypes.analytics,
          'creator': client.userID,
        }),
      ),
    );
    int memberRequests() => FakeMatrixApi.calledEndpoints.entries
        .where((entry) => entry.key.contains(Uri.encodeComponent(brokenId)))
        .fold(0, (sum, entry) => sum + entry.value.length);

    // Every timer the store makes from here on is counted.
    var timers = 0;
    await runZoned(
      () async {
        await watch();
        final afterFirstRead = memberRequests();
        expect(afterFirstRead, greaterThan(0));

        // No room changes: the store's own timer asks again.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(memberRequests(), greaterThan(afterFirstRead));

        // Once the learner has left the room, nothing asks for it again.
        client.rooms.removeWhere((room) => room.id == brokenId);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final timersAfterLeaving = timers;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(timers - timersAfterLeaving, lessThan(5), reason: 'no loop');
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          timers++;
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
  });

  test('a ping read that takes too long is given up and tried again', () async {
    CoursePingStore.seatCheckInterval = const Duration(milliseconds: 50);
    addTearDown(
      () => CoursePingStore.seatCheckInterval = const Duration(minutes: 1),
    );
    addTearDown(
      () => CoursePingStore.readTimeout = const Duration(seconds: 30),
    );
    final pinged = course('!slow$testCounter:x');
    await watch();

    // No read can finish in no time at all: every one is given up, and the
    // refresh still ends.
    CoursePingStore.readTimeout = Duration.zero;
    await pingArrives(pinged, '!a:x', day: 2);
    expect(store.numberOf(pinged), 0);

    // With time to answer, the ping store's own timer reads the room again.
    CoursePingStore.readTimeout = const Duration(seconds: 30);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await CoursePingStore.of(client).refresh();
    expect(store.numberOf(pinged), 1);
  });

  group('a course read that fails', () {
    late SentryCaptureHarness sentry;

    setUp(() async {
      sentry = SentryCaptureHarness();
      await sentry.init();
    });
    tearDown(() => sentry.close());

    /// An admin course with an unread ping, some of whose members only the
    /// server can give.
    Future<void> courseMissingMembers(String id) async {
      final room = course(id, ownPowerLevel: SpaceConstants.powerLevelOfAdmin);
      room.summary.mJoinedMemberCount = 3;
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'missing$testCounter',
          rooms: RoomsUpdate(
            join: {
              id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      eventId: '\$missing$testCounter:x',
                      type: EventTypes.Message,
                      content: {
                        'msgtype': MessageTypes.Text,
                        'body': 'join my activity!',
                        CoursePingConstants.coursePingRoomId: '!session:x',
                        CoursePingConstants.coursePingActivityId: 'activity-1',
                      },
                      senderId: '@other:example.com',
                      originServerTs: DateTime.utc(2026, 1, 2),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      );
    }

    test('is reported while the account is signed in', () async {
      await courseMissingMembers('!failing$testCounter:x');

      final event = await sentry.capture(() => unawaited(watch()));

      expect(event.throwable, isA<MatrixException>());
    });

    test('is not reported when sign-out landed during it '
        '(CLIENT-F0R)', () async {
      await courseMissingMembers('!signedOut$testCounter:x');
      // The token goes as the member list is asked for, so the server's
      // refusal comes back to a signed-out account.
      var signedOut = false;
      final server = client.httpClient;
      client.httpClient = _OnMemberRead(server, () {
        client.bearerToken = null;
        signedOut = true;
      });
      addTearDown(() => client.httpClient = server);

      await sentry.expectNoReport(store.refresh);

      expect(signedOut, isTrue, reason: 'the read had begun');
    });
  });

  test('a cleared cache loads the returning course again', () async {
    final id = '!cleared$testCounter:x';
    final first = course(id, ownPowerLevel: SpaceConstants.powerLevelOfAdmin);
    await watch();
    expect(store.numberOf(first), 0);

    // The same course comes back as a new object, and its request to join
    // is in the device's store and not yet in memory.
    client.rooms.remove(first);
    final again = course(id, ownPowerLevel: SpaceConstants.powerLevelOfAdmin);
    await client.database.storeEventUpdate(
      id,
      MatrixEvent(
        eventId: '\$knock$testCounter:x',
        type: EventTypes.RoomMember,
        content: {'membership': 'knock'},
        stateKey: '@asking:x.org',
        senderId: '@asking:x.org',
        originServerTs: DateTime.utc(2026),
      ),
      EventUpdateType.state,
      client,
    );
    await syncAndRefresh(again, JoinedRoomUpdate());

    expect(store.numberOf(again), 1);
  });

  test('an answered request leaves the number', () async {
    final asked = course('!answered$testCounter:x');
    final analyticsId = '!analyticsAnswered$testCounter:x';
    analyticsRoomAskedFor(asked, analyticsId);
    await watch();
    expect(store.numberOf(asked), 1);

    // Sharing with the course ends every request for it.
    client
        .getRoomById(analyticsId)!
        .setState(
          state(PangeaEventTypes.courseShare, {
            'by': client.userID,
          }, stateKey: asked.id),
        );
    await store.refresh();

    expect(store.numberOf(asked), 0);
  });

  test('an icon for several courses carries their sum', () async {
    final courses = [
      course('!sumInvited$testCounter:x', membership: Membership.invite),
      course('!sumQuiet$testCounter:x'),
      course(
        '!sumAdmin$testCounter:x',
        ownPowerLevel: SpaceConstants.powerLevelOfAdmin,
        knocking: const ['@a:x'],
      ),
    ];
    await watch();

    expect(store.sumOf(courses), 2);
    expect(store.sumOf(const []), 0);
  });

  group('the badge', () {
    Future<b.Badge> pumpBadge(WidgetTester tester, int number) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: CourseNumberBadge(number: number, child: const SizedBox()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.widget<b.Badge>(find.byType(b.Badge));
    }

    testWidgets('shows the number', (tester) async {
      expect((await pumpBadge(tester, 2)).showBadge, isTrue);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('is not drawn at zero', (tester) async {
      expect((await pumpBadge(tester, 0)).showBadge, isFalse);
    });
  });
}

/// Applies [update] to [course] as a sync would, tells the client's listeners
/// and waits for the store to have read it. `handleSync` alone does not
/// announce the update.
Future<void> syncAndRefresh(Room course, JoinedRoomUpdate update) async {
  final client = course.client;
  final sync = SyncUpdate(
    nextBatch: 'batch${update.hashCode}',
    rooms: RoomsUpdate(join: {course.id: update}),
  );
  await client.handleSync(sync);
  client.onSync.add(sync);
  await Future<void>.delayed(Duration.zero);
  await CoursePingStore.of(client).refresh();
  await CourseNumberStore.of(client).refresh();
}

/// Calls [onMemberRead] as a room's member list is asked for, and sends every
/// request on to [_inner].
class _OnMemberRead extends http.BaseClient {
  _OnMemberRead(this._inner, this.onMemberRead);

  final http.Client _inner;
  final VoidCallback onMemberRead;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.path.endsWith('/members')) onMemberRead();
    return _inner.send(request);
  }
}
