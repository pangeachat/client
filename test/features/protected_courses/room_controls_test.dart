import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import '../../pangea/get_test_client.dart';

/// Which rooms the client reads as a direct message for the Protected course
/// controls, and whom it reads as the other person's course, matching
/// synapse-pangea-chat student_invitations/controls.py: any room no course
/// owns whose joined and invited members are two people is a direct message,
/// marked direct or not; the other person is in the course when the server
/// has them joined to it.

/// The course's member list, as the server answers it; everything else goes
/// to the SDK's fake server.
class _Server extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final Map<String, List<String>> joined = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = Uri.decodeComponent(request.url.path);
    for (final entry in joined.entries) {
      if (path.endsWith('/rooms/${entry.key}/members')) {
        final chunk = [
          for (final userId in entry.value)
            {
              'type': EventTypes.RoomMember,
              'state_key': userId,
              'sender': userId,
              'content': {'membership': 'join'},
              'event_id': '\$member$userId',
              'origin_server_ts': 0,
              'room_id': entry.key,
            },
        ];
        return Future.value(
          http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'chunk': chunk}))),
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
      }
    }
    return _matrix.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    databaseFactory = databaseFactoryFfi;
    final tempDir = await Directory.systemTemp.createTemp('room_controls');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
  });

  const course = '!course:fakeServer.notExisting';
  const teacher = '@teacher:fakeServer.notExisting';
  const classmate = '@classmate:fakeServer.notExisting';
  const outsider = '@outsider:fakeServer.notExisting';

  late Client client;
  late _Server server;

  Event state(
    Room room,
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
  }) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: teacher,
    eventId: '\$$type$stateKey${room.id}',
    originServerTs: DateTime.now(),
    room: room,
  );

  void controls({
    bool inCourseCalls = true,
    bool outsideCalls = false,
    bool outsideDms = false,
    bool? outsideMedia,
    bool? inCourseMedia,
  }) => ProtectedCourseStatusStore.instance.debugSet(
    client.userID!,
    ProtectedCourseStatus.fromJson({
      'courses': [
        {
          'room_id': course,
          'admin': false,
          'management': {
            'in_course': {
              'other_courses': true,
              'dms': true,
              'calls': inCourseCalls,
              'media': ?inCourseMedia,
            },
            'outside': {
              'other_courses': false,
              'dms': outsideDms,
              'calls': outsideCalls,
              'media': ?outsideMedia,
            },
          },
        },
      ],
    }),
  );

  /// A two-person room no course owns; [direct] marks it as a direct chat.
  Room chat(String id, List<String> others, {bool direct = false}) {
    final room = Room(
      id: id,
      client: client,
      summary: RoomSummary.fromJson({
        'm.joined_member_count': others.length + 1,
        'm.invited_member_count': 0,
        'm.heroes': others,
      }),
    );
    for (final userId in [client.userID!, ...others]) {
      room.setState(
        state(room, EventTypes.RoomMember, {
          'membership': 'join',
        }, stateKey: userId),
      );
    }
    if (direct) {
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          others.single: [id],
        },
      );
    }
    client.rooms.add(room);
    return room;
  }

  setUp(() async {
    ProtectedCourseStatusStore.instance.clear();
    server = _Server();
    client = await getTestClient(httpClient: server);
    final space = Room(
      id: course,
      client: client,
      // The student, the teacher and a classmate; the client has loaded
      // none of their memberships, as after a restart.
      summary: RoomSummary.fromJson({
        'm.joined_member_count': 3,
        'm.invited_member_count': 0,
        'm.heroes': [teacher, classmate],
      }),
    );
    space.setState(state(space, EventTypes.RoomCreate, {'type': 'm.space'}));
    space.setState(
      state(space, EventTypes.RoomPowerLevels, {
        'users': {teacher: 100},
      }),
    );
    space.setState(
      state(space, 'pangea.course_management', {'protected': true}),
    );
    client.rooms.add(space);
    server.joined[course] = [client.userID!, teacher, classmate];
  });

  tearDown(() async {
    ProtectedCourseStatusStore.instance.clear();
    await client.dispose();
  });

  /// Reads [answer] once, lets whatever it asked the server for land, then
  /// reads it again.
  Future<T> settled<T>(T Function() answer) async {
    answer();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return answer();
  }

  test('a two-person group with someone outside the course is a direct '
      'message: outside messages off locks it', () async {
    final group = chat('!group:fakeServer.notExisting', [outsider]);
    expect(group.isDirectChat, isFalse);
    controls(outsideDms: false);
    final refusal = await settled(() => group.sendRefusal);
    expect(refusal?.control, 'outside.dms');
    expect(refusal?.controlBy, 'you');
  });

  test('a group of three is not a direct message', () async {
    final group = chat('!three:fakeServer.notExisting', [outsider, classmate]);
    controls(outsideDms: false);
    expect(await settled(() => group.sendRefusal), isNull);
  });

  test('calls in the course off: a direct message with a classmate whose '
      'membership was not loaded refuses the call', () async {
    final dm = chat('!dm:fakeServer.notExisting', [classmate], direct: true);
    controls(inCourseCalls: false, outsideCalls: true);
    expect((await settled(() => dm.callRefusal))?.control, 'in_course.calls');
  });

  test('calls in the course off: a call with someone outside stays', () async {
    final dm = chat('!dm:fakeServer.notExisting', [outsider], direct: true);
    controls(inCourseCalls: false, outsideCalls: true, outsideDms: true);
    expect(await settled(() => dm.callRefusal), isNull);
  });

  test('the course teacher is always reachable', () async {
    final dm = chat('!dm:fakeServer.notExisting', [teacher], direct: true);
    controls(inCourseCalls: false);
    expect(await settled(() => dm.callRefusal), isNull);
    expect(await settled(() => dm.sendRefusal), isNull);
  });

  test('images and videos off: refused in a group, not with the teacher, '
      'and allowed in a course Protected before the switch', () async {
    final group = chat('!three:fakeServer.notExisting', [outsider, classmate]);
    final dm = chat('!dm:fakeServer.notExisting', [teacher], direct: true);
    controls();
    expect(await settled(() => group.mediaRefusal), isNull);
    controls(outsideMedia: false);
    final refusal = await settled(() => group.mediaRefusal);
    expect(refusal?.control, 'outside.media');
    expect(refusal?.controlBy, 'you');
    expect(await settled(() => dm.mediaRefusal), isNull);
    // A classmate whose membership was not loaded: in the course.
    final mate = chat('!mate:fakeServer.notExisting', [classmate]);
    expect(await settled(() => mate.mediaRefusal), isNull);
    controls(outsideMedia: true, inCourseMedia: false);
    expect(
      (await settled(() => mate.mediaRefusal))?.control,
      'in_course.media',
    );
    expect(await settled(() => group.mediaRefusal), isNull);
    // A room of two whose other person is not known: not sure, nothing hidden.
    final unknown = Room(
      id: '!unknown:fakeServer.notExisting',
      client: client,
      summary: RoomSummary.fromJson({
        'm.joined_member_count': 2,
        'm.invited_member_count': 0,
      }),
    );
    client.rooms.add(unknown);
    expect(await settled(() => unknown.mediaRefusal), isNull);
  });

  group('a suspended account', () {
    void suspended({bool value = true}) =>
        ProtectedCourseStatusStore.instance.debugSet(
          client.userID!,
          ProtectedCourseStatus.fromJson({
            'courses': [
              {'room_id': course, 'admin': false, 'management': {}},
            ],
            'suspension': {'suspended': value, 'room_id': course},
          }),
        );

    /// [chat] with its join rule, as the app makes direct chats.
    Room dm(String id, String other, {String joinRule = 'invite'}) {
      final room = chat(id, [other], direct: true);
      room.setState(
        state(room, EventTypes.RoomJoinRules, {'join_rule': joinRule}),
      );
      return room;
    }

    test('keeps the box in a direct chat with a managing course\'s admin, '
        'whose membership has not loaded', () async {
      final teacherDm = dm('!t:fakeServer.notExisting', teacher);
      suspended();
      expect(teacherDm.suspendedMessageAllowed, isTrue);
      expect(teacherDm.sendRefusal, isNull);
      // No calls there either.
      expect(teacherDm.callRefusal?.control, ProtectedRefusal.suspended);
    });

    test('keeps the box in a direct chat with Pangea support', () {
      final supportDm = dm(
        '!sup:fakeServer.notExisting',
        Environment.supportUserId,
      );
      suspended();
      expect(supportDm.suspendedMessageAllowed, isTrue);
    });

    test('pauses a direct chat with a classmate', () async {
      final classmateDm = dm('!c:fakeServer.notExisting', classmate);
      suspended();
      expect(
        (await settled(() => classmateDm.sendRefusal))?.control,
        ProtectedRefusal.suspended,
      );
    });

    test('pauses a chat with the admin anyone may join, or not marked '
        'direct', () {
      final public = dm(
        '!p:fakeServer.notExisting',
        teacher,
        joinRule: 'public',
      );
      final unmarked = chat('!u:fakeServer.notExisting', [teacher]);
      unmarked.setState(
        state(unmarked, EventTypes.RoomJoinRules, {'join_rule': 'invite'}),
      );
      suspended();
      expect(public.suspendedMessageAllowed, isFalse);
      expect(unmarked.suspendedMessageAllowed, isFalse);
      expect(public.sendRefusal?.control, ProtectedRefusal.suspended);
    });

    test('pauses a chat where a third person is knocking', () {
      final knocked = dm('!k:fakeServer.notExisting', teacher);
      knocked.setState(
        state(knocked, EventTypes.RoomMember, {
          'membership': 'knock',
        }, stateKey: outsider),
      );
      suspended();
      expect(knocked.suspendedMessageAllowed, isFalse);
    });

    test('pauses a chat the admin has left', () {
      final left = dm('!l:fakeServer.notExisting', teacher);
      left.setState(
        state(left, EventTypes.RoomMember, {
          'membership': 'leave',
        }, stateKey: teacher),
      );
      suspended();
      expect(left.suspendedMessageAllowed, isFalse);
    });

    test("refuses joining a course's rooms", () {
      suspended();
      expect(
        client.getRoomById(course)!.joinChildRefusal('!x:x')?.control,
        ProtectedRefusal.suspended,
      );
    });

    test('reinstated: nothing is paused', () {
      final classmateDm = dm('!c2:fakeServer.notExisting', classmate);
      suspended(value: false);
      expect(classmateDm.sendRefusal, isNull);
      expect(classmateDm.callRefusal, isNull);
    });
  });
}
