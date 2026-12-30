import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import '../../pangea/get_test_client.dart';

/// #10069: a member whose local copy lacks a course could not open it. The
/// server treats a code or join for a room the account is already in as a
/// no-op, so no sync brings the room, and it refuses a knock from a member.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = '@test:fakeServer.notExisting';
  const planId = 'plan-10069';

  late Client client;
  late FakeMatrixApi api;
  // Distinct room ids per test: sqflite's ':memory:' database is shared
  // process-wide, so rooms outlive a client.
  var roomCounter = 0;
  late String roomId;

  String path(String prefix, [String suffix = '']) =>
      '/client/v3/$prefix/${Uri.encodeComponent(roomId)}$suffix';

  MatrixEvent stateEvent(
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
  }) => MatrixEvent(
    type: type,
    stateKey: stateKey,
    senderId: '@admin:fakeServer.notExisting',
    eventId: '\$$type$stateKey',
    originServerTs: DateTime.fromMillisecondsSinceEpoch(0),
    content: content,
  );

  /// The course's state as the server holds it, with this account's
  /// membership as [membership].
  List<Map<String, Object?>> courseState(String membership) => [
    stateEvent(EventTypes.RoomCreate, {'type': 'm.space'}).toJson(),
    stateEvent(EventTypes.RoomJoinRules, {'join_rule': 'knock'}).toJson(),
    stateEvent(PangeaEventTypes.coursePlan, {'uuid': planId}).toJson(),
    stateEvent(EventTypes.RoomMember, {
      'membership': 'join',
    }, stateKey: '@admin:fakeServer.notExisting').toJson(),
    stateEvent(EventTypes.RoomMember, {
      'membership': membership,
    }, stateKey: me).toJson(),
  ];

  void serveState(String membership) =>
      api.api['GET']![path('rooms', '/state')] = (_) => courseState(membership);

  /// #10078: a sync that brings a room the local copy lacks as one new event
  /// alone — the account's own member event after a profile change — leaves
  /// a joined room with no state and no course plan.
  Future<void> syncEmptyJoinedRoom() => client.database.transaction(
    () => client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  stateEvent(EventTypes.RoomMember, {
                    'membership': 'join',
                    'displayname': 'New name',
                  }, stateKey: me),
                ],
              ),
            ),
          },
        ),
      ),
    ),
  );

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('joined_room_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
    dotenv.testLoad(mergeWith: {'FRONTEND_URL': 'https://app.example.org'});
  });

  setUp(() async {
    roomId = '!course${roomCounter++}:fakeServer.notExisting';
    client = await getTestClient(
      importantStateEvents: {PangeaEventTypes.coursePlan},
    );
    api = FakeMatrixApi.currentApi!;
  });

  tearDown(() async {
    JoinRoomAnalyticsAccessClientExtension.syncWait = const Duration(
      seconds: 10,
    );
    await client.dispose();
  });

  group('loadJoinedRoomFromServer', () {
    test('adds a joined room with its course plan', () async {
      serveState('join');

      final room = await client.loadJoinedRoomFromServer(roomId);

      expect(room, isNotNull);
      expect(client.getRoomById(roomId)?.membership, Membership.join);
      expect(client.getRoomById(roomId)?.coursePlan?.uuid, planId);
      expect(room!.summary.mJoinedMemberCount, 2);
    });

    test('keeps a joined room a sync already brought', () async {
      // The sync loop applied newer state while the state was being read.
      await client.database.transaction(
        () => client.handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(
              join: {
                roomId: JoinedRoomUpdate(
                  state: [
                    stateEvent(EventTypes.RoomCreate, {'type': 'm.space'}),
                    stateEvent(PangeaEventTypes.coursePlan, {
                      'uuid': 'plan-newer',
                    }),
                    stateEvent(EventTypes.RoomMember, {
                      'membership': 'join',
                    }, stateKey: me),
                  ],
                ),
              },
            ),
          ),
        ),
      );
      serveState('join');

      final room = await client.loadJoinedRoomFromServer(roomId);

      expect(room?.coursePlan?.uuid, 'plan-newer');
    });

    test('adds nothing when the server says the account left', () async {
      serveState('leave');

      expect(await client.loadJoinedRoomFromServer(roomId), isNull);
      expect(client.getRoomById(roomId), isNull);
    });

    test('adds nothing when the server refuses the state', () async {
      api.api['GET']![path('rooms', '/state')] = (_) => {
        'errcode': 'M_FORBIDDEN',
        'error': 'You are not in this room',
      };

      expect(await client.loadJoinedRoomFromServer(roomId), isNull);
      expect(client.getRoomById(roomId), isNull);
    });
  });

  group('an empty joined room (#10078)', () {
    test('is joined locally but has no state', () async {
      await syncEmptyJoinedRoom();

      expect(client.getRoomById(roomId)?.membership, Membership.join);
      expect(client.getRoomById(roomId)?.coursePlan, isNull);
      expect(client.hasJoinedRoomWithState(roomId), isFalse);
    });

    test('loadJoinedRoomFromServer fills it with its state', () async {
      await syncEmptyJoinedRoom();
      serveState('join');

      final room = await client.loadJoinedRoomFromServer(roomId);

      expect(room?.coursePlan?.uuid, planId);
      expect(client.hasJoinedRoomWithState(roomId), isTrue);
    });

    test('ensureJoinedRoomWithState takes it from the server', () async {
      await syncEmptyJoinedRoom();
      serveState('join');

      expect(await client.ensureJoinedRoomWithState(roomId), isTrue);
      expect(client.getRoomById(roomId)?.coursePlan?.uuid, planId);
    });

    test('ensureJoinedRoomWithState is false when the server says the '
        'account left', () async {
      await syncEmptyJoinedRoom();
      serveState('leave');

      expect(await client.ensureJoinedRoomWithState(roomId), isFalse);
    });

    test('a class code for it loads the course without a join', () async {
      await syncEmptyJoinedRoom();
      api.api['POST']!['/_synapse/client/pangea/v1/knock_with_code'] = (_) => {
        'rooms': <String>[],
        'already_joined': [roomId],
      };
      serveState('join');
      var joinCalls = 0;
      api.api['POST']![path('rooms', '/join')] = (_) {
        joinCalls++;
        return {'room_id': roomId};
      };

      final result = await SpaceCodeController.joinSpaceWithCode(
        'abc1234',
        client: client,
        showLoading: false,
      );

      expect(result.asValue?.value.roomId, roomId);
      expect(joinCalls, 0);
      // Onboarding reads the course straight away instead of waiting 10 s
      // and going on without it (CLIENT-F9K).
      expect(
        await client
            .getCourseIdByRoomId(roomId)
            .timeout(const Duration(seconds: 2)),
        planId,
      );
    });
  });

  group('a joined room with its state', () {
    Future<void> loadCourse() async {
      serveState('join');
      await client.loadJoinedRoomFromServer(roomId);
    }

    test('ensureJoinedRoomWithState reads nothing from the server', () async {
      await loadCourse();
      var reads = 0;
      api.api['GET']![path('rooms', '/state')] = (_) {
        reads++;
        return courseState('join');
      };

      expect(await client.ensureJoinedRoomWithState(roomId), isTrue);
      expect(reads, 0);
    });

    test('a class code for it reads nothing from the server', () async {
      await loadCourse();
      api.api['POST']!['/_synapse/client/pangea/v1/knock_with_code'] = (_) => {
        'rooms': <String>[],
        'already_joined': [roomId],
      };
      var reads = 0;
      api.api['GET']![path('rooms', '/state')] = (_) {
        reads++;
        return courseState('join');
      };

      final result = await SpaceCodeController.joinSpaceWithCode(
        'abc1234',
        client: client,
        showLoading: false,
      );

      expect(result.asValue?.value.roomId, roomId);
      expect(result.asValue?.value.alreadyJoined, isTrue);
      expect(reads, 0);
    });
  });

  test('ensureJoinedRoomWithState is false for a room the copy does not '
      'have joined', () async {
    expect(await client.ensureJoinedRoomWithState(roomId), isFalse);
  });

  group('knockUnlessJoined', () {
    void refuseKnock() => api.api['POST']![path('knock')] = (_) => {
      'errcode': 'M_FORBIDDEN',
      'error': 'You cannot knock on a room you are already in',
    };

    test('a refused knock from a member loads the course', () async {
      refuseKnock();
      serveState('join');

      expect(
        await client.knockUnlessJoined(roomId),
        KnockOutcome.alreadyJoined,
      );
      expect(client.getRoomById(roomId)?.coursePlan?.uuid, planId);
      expect(client.hasKnockedRoom(roomId), isFalse);
    });

    test('a refused knock from a non-member is rethrown', () async {
      refuseKnock();
      api.api['GET']![path('rooms', '/state')] = (_) => {
        'errcode': 'M_FORBIDDEN',
        'error': 'You are not in this room',
      };

      await expectLater(
        client.knockUnlessJoined(roomId),
        throwsA(
          isA<MatrixException>().having(
            (e) => e.error,
            'error',
            MatrixError.M_FORBIDDEN,
          ),
        ),
      );
      expect(client.getRoomById(roomId), isNull);
    });
  });

  test('a class code for a course the account is already in opens it '
      'without a join or a sync', () async {
    api.api['POST']!['/_synapse/client/pangea/v1/knock_with_code'] = (_) => {
      'rooms': <String>[],
      'already_joined': [roomId],
    };
    serveState('join');
    var joinCalls = 0;
    api.api['POST']![path('rooms', '/join')] = (_) {
      joinCalls++;
      return {'room_id': roomId};
    };

    final result = await SpaceCodeController.joinSpaceWithCode(
      'abc1234',
      client: client,
      showLoading: false,
    );

    expect(result.asValue?.value.roomId, roomId);
    expect(result.asValue?.value.alreadyJoined, isTrue);
    expect(joinCalls, 0);
    // Onboarding reads the course straight away instead of waiting for a
    // sync that never comes (CLIENT-F9K).
    expect(await client.getCourseIdByRoomId(roomId), planId);
  });

  test('a class code still joins when the server no longer has the account '
      'in the room', () async {
    JoinRoomAnalyticsAccessClientExtension.syncWait = const Duration(
      milliseconds: 50,
    );
    api.api['POST']!['/_synapse/client/pangea/v1/knock_with_code'] = (_) => {
      'rooms': <String>[],
      'already_joined': [roomId],
    };
    serveState('leave');
    var joinCalls = 0;
    api.api['POST']![path('rooms', '/join')] = (_) {
      joinCalls++;
      return {'room_id': roomId};
    };

    final result = await SpaceCodeController.joinSpaceWithCode(
      'abc1234',
      client: client,
      showLoading: false,
    );

    expect(result.asValue?.value.roomId, roomId);
    // The app joined it, so it is a new join whatever the code's answer said.
    expect(result.asValue?.value.alreadyJoined, isFalse);
    expect(joinCalls, 1);
  });

  test('a join the server accepts with no sync loads the room from the '
      'server', () async {
    JoinRoomAnalyticsAccessClientExtension.syncWait = const Duration(
      milliseconds: 50,
    );
    api.api['POST']![path('rooms', '/join')] = (_) => {'room_id': roomId};
    serveState('join');

    final resp = await client.joinRoomByIdWithAccessCheck(roomId);

    expect(resp.roomId, roomId);
    expect(client.getRoomById(roomId)?.membership, Membership.join);
    expect(client.getRoomById(roomId)?.coursePlan?.uuid, planId);
  });
}
