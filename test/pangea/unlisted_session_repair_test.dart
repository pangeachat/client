// #10321 — a launch creates the session room and lists it in its course in a
// second request. An app closed between the two left an unfinished session
// its course never listed, so the course page showed the activity as not
// started and offered another session, and nothing listed it later.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/activity_sessions/unlisted_session_repair.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'get_test_client.dart';

const _me = '@test:fakeServer.notExisting';
const _coursemate = '@mate:fakeServer.notExisting';
const _course = '!course:fakeServer.notExisting';
const _activity = 'act-1';

/// The room id FakeMatrixApi's createRoom always answers.
const _launched = '!1234:fakeServer.notExisting';

/// How a write of a session's listing in the course is answered.
enum _Listing { accepted, refusedByControl, failing }

/// FakeMatrixApi, except that it answers and records every write of a course's
/// child list and of a session's parent link, and records every leave.
class _CourseServer extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();

  _Listing listing = _Listing.accepted;

  /// The session room ids written into the course's child list, in order.
  final List<String> listed = [];
  final List<String> left = [];

  http.StreamedResponse _json(int status, Map<String, Object?> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (request.method == 'PUT') {
      const childPath = '/rooms/$_course/state/${EventTypes.SpaceChild}/';
      final at = path.indexOf(childPath);
      if (at != -1) {
        listed.add(path.substring(at + childPath.length));
        return switch (listing) {
          _Listing.accepted => _json(200, {'event_id': r'$child'}),
          _Listing.refusedByControl => _json(403, {
            'errcode': 'M_FORBIDDEN',
            'error': 'Not allowed by the course that manages this account',
            ProtectedRefusal.controlField: 'outside.other_courses',
          }),
          _Listing.failing => _json(500, {
            'errcode': 'M_UNKNOWN',
            'error': 'Internal server error',
          }),
        };
      }
      if (path.contains('/state/${EventTypes.SpaceParent}/')) {
        return _json(200, {'event_id': r'$parent'});
      }
    }
    if (path.endsWith('/leave')) left.add(path);
    return _matrix.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late _CourseServer server;
  late UnlistedSessionRepair repair;
  var batch = 0;
  var sessionCounter = 0;

  MatrixEvent state(
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
    String sender = _me,
  }) => MatrixEvent(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: sender,
    eventId: '\$${type}_${stateKey}_${batch}_${sessionCounter++}',
    originServerTs: DateTime.utc(2026, 9, 4),
  );

  Future<void> serverSync({
    Map<String, List<MatrixEvent>> join = const {},
    Map<String, List<MatrixEvent>> leave = const {},
  }) => client.database.transaction(
    () => client.handleSync(
      SyncUpdate(
        nextBatch: 'b${batch++}',
        rooms: RoomsUpdate(
          join: {
            for (final MapEntry(:key, :value) in join.entries)
              key: JoinedRoomUpdate(state: value),
          },
          leave: {
            for (final MapEntry(:key, :value) in leave.entries)
              key: LeftRoomUpdate(state: value),
          },
        ),
      ),
    ),
  );

  List<MatrixEvent> courseState({List<MatrixEvent> children = const []}) => [
    state(EventTypes.RoomCreate, {'type': 'm.space'}),
    ...children,
  ];

  /// A session room the account launched from the course: it created the room,
  /// so it is the room's admin, and it holds the one taken seat.
  List<MatrixEvent> sessionState({
    String? sourceCourseId = _course,
    String? finishedAt,
    String creator = _me,
  }) => [
    state(EventTypes.RoomCreate, {
      'type': '${PangeaRoomTypes.activitySession}:$_activity',
    }, sender: creator),
    state(PangeaEventTypes.activityPlan, {
      ActivitySessionConstants.activityId: _activity,
      ActivitySessionConstants.sourceCourseId: ?sourceCourseId,
    }, sender: creator),
    state(PangeaEventTypes.activityRole, {
      'roles': {
        'r1': {
          'id': 'r1',
          'user_id': _me,
          'role': 'Fan',
          'finished_at': finishedAt,
          'archived_at': null,
        },
      },
    }, sender: creator),
  ];

  String newSessionId() => '!session${sessionCounter++}:fakeServer.notExisting';

  // For asserting that nothing happens: turns in which a listing that should
  // not be written would show up.
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> settleUntil(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    // The launch's bot invite reads the bot's name from the environment.
    final tempDir = await Directory.systemTemp.createTemp('unlisted_session');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});

    SessionCourseListingClaims.resetForTest();
    server = _CourseServer();
    client = await getTestClient(
      // As the app preloads them (client_manager.dart).
      importantStateEvents: {
        PangeaEventTypes.activityPlan,
        PangeaEventTypes.activityRole,
        EventTypes.RoomPowerLevels,
      },
      httpClient: server,
    );
    repair = UnlistedSessionRepair(client: client);
  });

  tearDown(() async {
    repair.dispose();
    await client.dispose();
  });

  group('rooms the account already holds when the app starts', () {
    /// Puts the course and one session in the account's rooms, then starts
    /// the repair and delivers the first server sync.
    Future<String> startWith({
      List<MatrixEvent>? course,
      required List<MatrixEvent> session,
      bool courseLeft = false,
    }) async {
      final sessionId = newSessionId();
      final courseEvents = course ?? courseState();
      await serverSync(
        join: {sessionId: session, if (!courseLeft) _course: courseEvents},
        leave: {if (courseLeft) _course: courseEvents},
      );
      repair.start();
      await serverSync();
      return sessionId;
    }

    test('an unfinished session its course never listed is listed', () async {
      final sessionId = await startWith(session: sessionState());
      await settleUntil(() => server.listed.isNotEmpty);
      expect(server.listed, [sessionId]);
    });

    test('once listed, the course shows the session as ongoing', () async {
      final sessionId = await startWith(session: sessionState());
      final course = client.getRoomById(_course)!;
      expect(course.activeActivityRoomId(_activity), isNull);

      await settleUntil(() => server.listed.isNotEmpty);
      // The server's copy of the write, as the next sync brings it.
      await serverSync(
        join: {
          _course: [
            state(EventTypes.SpaceChild, {
              'via': ['fakeServer.notExisting'],
            }, stateKey: sessionId),
          ],
        },
      );
      expect(course.activeActivityRoomId(_activity), sessionId);
      await settle();
      expect(server.listed, [sessionId], reason: 'listed once');
    });

    test('a finished session is not listed', () async {
      await startWith(
        session: sessionState(finishedAt: '2026-09-04T13:55:30.569Z'),
      );
      await settle();
      expect(server.listed, isEmpty);
    });

    test(
      'a session naming a course the learner has left is not listed',
      () async {
        await startWith(session: sessionState(), courseLeft: true);
        await settle();
        expect(server.listed, isEmpty);
      },
    );

    test('a session started outside a course is not listed', () async {
      await startWith(session: sessionState(sourceCourseId: null));
      await settle();
      expect(server.listed, isEmpty);
    });

    test('a session the course lists is left alone', () async {
      final sessionId = newSessionId();
      await serverSync(
        join: {
          sessionId: sessionState(),
          _course: courseState(
            children: [
              state(EventTypes.SpaceChild, {
                'via': ['fakeServer.notExisting'],
              }, stateKey: sessionId),
            ],
          ),
        },
      );
      repair.start();
      await serverSync();
      await settle();
      expect(server.listed, isEmpty);
    });

    test('a session someone removed from the course is not put back', () async {
      final sessionId = newSessionId();
      await serverSync(
        join: {
          sessionId: sessionState(),
          _course: courseState(
            children: [state(EventTypes.SpaceChild, {}, stateKey: sessionId)],
          ),
        },
      );
      repair.start();
      await serverSync();
      await settle();
      expect(server.listed, isEmpty);
    });

    test("a coursemate's session the account only joined is not listed: it "
        'cannot write the session half of the link', () async {
      await startWith(
        session: [
          ...sessionState(creator: _coursemate),
          state(EventTypes.RoomPowerLevels, {
            'state_default': 50,
            'users': {_coursemate: 100},
          }, sender: _coursemate),
        ],
      );
      await settle();
      expect(server.listed, isEmpty);
    });

    test("a course's control refusing the listing leaves the session where it "
        'is, and is not asked again', () async {
      server.listing = _Listing.refusedByControl;
      final sessionId = await startWith(session: sessionState());
      await settleUntil(() => server.listed.isNotEmpty);
      await settle();

      // The session changing again brings it back through the check.
      await serverSync(join: {sessionId: sessionState()});
      await settle();

      expect(server.listed, [sessionId]);
      expect(server.left, isEmpty);
      expect(client.getRoomById(sessionId)!.membership, Membership.join);
    });
  });

  test('a session that arrives in a later sync is listed', () async {
    await serverSync(join: {_course: courseState()});
    repair.start();
    await serverSync();
    await settle();
    expect(server.listed, isEmpty);

    final sessionId = newSessionId();
    await serverSync(join: {sessionId: sessionState()});
    await settleUntil(() => server.listed.isNotEmpty);
    expect(server.listed, [sessionId]);
  });

  group('a session being launched', () {
    ActivityPlanModel plan() => ActivityPlanModel(
      req: ActivityPlanRequest(
        topic: 'jobs',
        mode: 'Roleplay',
        objective: 'introduce yourself',
        media: MediaEnum.nan,
        cefrLevel: LanguageLevelTypeEnum.a1,
        languageOfInstructions: 'en',
        targetLanguage: 'de',
        numberOfParticipants: 2,
      ),
      title: 'Speed-Dating Interview',
      learningObjective: 'lo',
      instructions: 'i',
      vocab: const [],
      activityId: _activity,
      roles: const {},
    );

    /// Launches from the course while the repair runs. The new room's state
    /// arrives in a sync after the launch has asked for the room, as it does
    /// from a server.
    Future<void> launchFromCourse() async {
      await serverSync(join: {_course: courseState()});
      repair.start();
      await serverSync();

      final launch = client.launchActivitySession(
        plan(),
        null,
        primarySpace: client.getRoomById(_course),
      );
      await settle();
      await serverSync(join: {_launched: sessionState()});
      await launch;
    }

    test('is listed by the launch alone', () async {
      await launchFromCourse();
      await settle();
      expect(server.listed, [_launched]);
    });

    test('is listed by the repair when the launch could not list it', () async {
      server.listing = _Listing.failing;
      await launchFromCourse();
      final launchTries = server.listed.length;
      expect(launchTries, greaterThan(0));

      server.listing = _Listing.accepted;
      await serverSync(join: {_launched: sessionState()});
      await settleUntil(() => server.listed.length > launchTries);
      expect(server.listed.length, launchTries + 1);
    });
  });
}
