import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'get_test_client.dart';

const _userId = '@test:fakeServer.notExisting';
const _teacher = '@teacher:fakeServer.notExisting';
const _courseId = '!course:fakeServer.notExisting';
const _chatId = '!chat:fakeServer.notExisting';
const _analyticsRoomId = '!analytics:fakeServer.notExisting';

/// The homeserver a course leave talks to. It answers the course's leave with
/// [courseLeaveStatus] and [courseLeaveErrcode], records every leave and kick
/// in order, and passes all other requests to [FakeMatrixApi].
class _Homeserver extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final List<String> calls = [];
  int courseLeaveStatus = 200;
  String courseLeaveErrcode = '';

  /// The student's membership of the course as the homeserver has it, read
  /// when a leave gets no answer.
  String courseMembership = 'join';

  /// Runs before a course leave that goes through is answered, as the
  /// leave's sync can land before its response.
  Future<void> Function()? beforeCourseLeft;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final segments = request.url.pathSegments;
    final action = segments.last;
    if (request.method == 'GET' &&
        segments.contains(_courseId) &&
        segments.contains(EventTypes.RoomMember)) {
      return _answer(200, {'membership': courseMembership});
    }
    if (request.method != 'POST' || (action != 'leave' && action != 'kick')) {
      return _matrix.send(request);
    }
    final roomId = segments[segments.length - 2];
    if (action == 'kick') {
      final body = jsonDecode((request as http.Request).body) as Map;
      calls.add('kick ${body['user_id']} from $roomId');
      return _answer(200, {});
    }
    calls.add('leave $roomId');
    if (roomId != _courseId) return _answer(200, {});
    if (courseLeaveStatus != 200) {
      return _answer(courseLeaveStatus, {
        'errcode': courseLeaveErrcode,
        'error': 'refused',
      });
    }
    await beforeCourseLeft?.call();
    return _answer(200, {});
  }

  http.StreamedResponse _answer(int status, Map<String, Object?> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}

/// Leaving a course leaves the course first: the homeserver refuses a managed
/// student's leave (managed-accounts.instructions.md), and a refused leave
/// must change nothing. A leave that goes through still stops the analytics
/// sharing (course-analytics-access.instructions.md) and leaves the chats.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Homeserver server;
  late Client client;

  setUpAll(() async {
    // The course's teachers are read without the bot, whose name
    // BotName.byEnvironment reads from GetStorage and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('leave_space');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
  });

  setUp(() async {
    server = _Homeserver();
    client = await getTestClient(httpClient: server);
  });

  tearDown(() => client.dispose());

  Event state(
    Room room,
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
  }) => Event(
    type: type,
    content: content,
    senderId: _userId,
    eventId: '\$$type-$stateKey-${room.id}',
    originServerTs: DateTime.utc(2026, 1, 1),
    stateKey: stateKey,
    room: room,
  );

  /// A course with one teacher and one chat, which the student is in, and
  /// the student's analytics room, which the teacher can see.
  Room joinCourse() {
    final course = Room(
      id: _courseId,
      client: client,
      membership: Membership.join,
    );
    course.setState(
      state(course, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
    );
    course.setState(
      state(course, EventTypes.RoomPowerLevels, {
        'users': {_userId: 0, _teacher: 100},
      }),
    );
    course.setState(
      state(course, EventTypes.SpaceChild, {
        'via': ['fakeServer.notExisting'],
      }, stateKey: _chatId),
    );
    final analytics = Room(
      id: _analyticsRoomId,
      client: client,
      membership: Membership.join,
    );
    analytics.setState(
      state(analytics, EventTypes.RoomCreate, {
        'type': PangeaRoomTypes.analytics,
        ModelKey.langCode: 'de',
      }),
    );
    for (final id in [_userId, _teacher]) {
      analytics.setState(
        state(analytics, EventTypes.RoomMember, {
          'membership': 'join',
        }, stateKey: id),
      );
    }
    analytics.summary = RoomSummary.fromJson({
      'm.joined_member_count': 2,
      'm.invited_member_count': 0,
    });
    client.rooms = [
      course,
      Room(id: _chatId, client: client, membership: Membership.join),
      analytics,
    ];
    return course;
  }

  test('a refused leave keeps the chats and the teacher\'s access', () async {
    server
      ..courseLeaveStatus = 403
      ..courseLeaveErrcode = MatrixError.M_FORBIDDEN.name;
    final course = joinCourse();

    await expectLater(
      course.leaveSpace(),
      throwsA(
        isA<MatrixException>().having(
          (e) => e.error,
          'error',
          MatrixError.M_FORBIDDEN,
        ),
      ),
    );

    expect(server.calls, ['leave $_courseId']);
  });

  // synapse-pangea-chat#452 refuses with a 500 when it cannot read whether
  // the student is managed.
  test('a leave the homeserver could not decide changes nothing', () async {
    server
      ..courseLeaveStatus = 500
      ..courseLeaveErrcode = MatrixError.M_UNKNOWN.name;
    final course = joinCourse();

    await expectLater(course.leaveSpace(), throwsException);

    expect(server.calls, ['leave $_courseId']);
    expect(client.rooms, contains(course));
    expect(course.membership, Membership.join);
  });

  test('a leave that goes through stops the sharing, then leaves the chats, '
      'even once its sync has dropped the course', () async {
    server.beforeCourseLeft = () => client.database.transaction(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'left',
          rooms: RoomsUpdate(leave: {_courseId: LeftRoomUpdate()}),
        ),
      ),
    );
    final course = joinCourse();

    await course.leaveSpace();

    expect(client.rooms, isNot(contains(course)));
    expect(course.membership, Membership.leave);
    expect(server.calls, [
      'leave $_courseId',
      'kick $_teacher from $_analyticsRoomId',
      'leave $_chatId',
    ]);
  });

  test('a leave whose answer was lost still stops the sharing once the '
      'homeserver has the student as left', () async {
    server
      ..courseLeaveStatus = 502
      ..courseMembership = 'leave';
    final course = joinCourse();

    await course.leaveSpace();

    expect(server.calls, [
      'leave $_courseId',
      'kick $_teacher from $_analyticsRoomId',
      'leave $_chatId',
    ]);
  });

  test('a course the homeserver no longer knows counts as left', () async {
    server
      ..courseLeaveStatus = 404
      ..courseLeaveErrcode = MatrixError.M_NOT_FOUND.name;
    final course = joinCourse();

    await course.leaveSpace();

    expect(server.calls, [
      'leave $_courseId',
      'kick $_teacher from $_analyticsRoomId',
      'leave $_chatId',
    ]);
  });
}
