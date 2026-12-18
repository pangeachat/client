import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart' show Result;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/chat_list_handle_space_tap.dart';
import 'package:fluffychat/utils/push_helper.dart';
import '../../pangea/get_test_client.dart';

/// A class-code join brings its own invite, which the app accepts without
/// asking, so that invite must not prompt or notify. Any later invite to the
/// same course is a new one, and must do both.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = '@test:fakeServer.notExisting';
  const teacher = '@teacher:fakeServer.notExisting';
  late String code;

  late Client client;
  late FakeMatrixApi api;
  late L10n l10n;
  var roomCounter = 0;
  late String roomId;
  late Completer<void> joinAccepted;

  MatrixEvent stateEvent(
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
  }) => MatrixEvent(
    type: type,
    stateKey: stateKey,
    senderId: teacher,
    eventId: '\$$type$stateKey$roomId',
    originServerTs: DateTime.now(),
    content: content,
  );

  List<MatrixEvent> courseState(String membership) => [
    stateEvent(EventTypes.RoomCreate, {'type': 'm.space'}),
    stateEvent(EventTypes.RoomName, {'name': 'Spanish 1'}),
    stateEvent(EventTypes.RoomJoinRules, {
      'join_rule': 'knock',
      'access_code': code,
    }),
    stateEvent(EventTypes.RoomMember, {'membership': membership}, stateKey: me),
  ];

  Future<void> sync(RoomsUpdate rooms) async {
    final update = SyncUpdate(nextBatch: '', rooms: rooms);
    await client.database.transaction(() => client.handleSync(update));
    // The sync loop announces each sync, which a join waits for.
    client.onSync.add(update);
    await pumpEventQueue();
    client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.finished));
    await pumpEventQueue();
  }

  Future<void> syncInvite() => sync(
    RoomsUpdate(
      invite: {
        roomId: InvitedRoomUpdate(
          inviteState: [
            for (final event in courseState('invite'))
              StrippedStateEvent(
                type: event.type,
                content: event.content,
                senderId: event.senderId,
                stateKey: event.stateKey,
              ),
          ],
        ),
      },
    ),
  );

  Future<void> syncJoin() => sync(
    RoomsUpdate(join: {roomId: JoinedRoomUpdate(state: courseState('join'))}),
  );

  Future<void> syncLeave() =>
      sync(RoomsUpdate(leave: {roomId: LeftRoomUpdate()}));

  /// Types the class code. The server invites and takes the join, and the call
  /// then waits for a sync to bring the joined course.
  Future<Result<JoinResponse>> startCodeJoin() =>
      SpaceCodeController.joinSpaceWithCode(
        code,
        client: client,
        showLoading: false,
      );

  /// A whole code join: the invite and the join arrive by sync, as from a real
  /// server, while the call waits for them.
  Future<void> joinWithCode() async {
    final join = startCodeJoin();
    await syncInvite();
    await joinAccepted.future;
    await pumpEventQueue();
    await syncJoin();
    expect((await join).isValue, isTrue);
  }

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('invite_after_code');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
    dotenv.testLoad(mergeWith: {'FRONTEND_URL': 'https://app.example.org'});
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  setUp(() async {
    roomId = '!invitedcourse${roomCounter++}:fakeServer.notExisting';
    code = 'abc1234';
    client = await getTestClient();
    api = FakeMatrixApi.currentApi!;
    api.api['POST']!['/_synapse/client/pangea/v1/knock_with_code'] = (_) => {
      'rooms': [roomId],
      'already_joined': <String>[],
    };
    api.api['POST']!['/client/v3/rooms/${Uri.encodeComponent(roomId)}/join'] =
        (_) {
          joinAccepted.complete();
          return {'room_id': roomId};
        };
    joinAccepted = Completer();
    api.api['GET']!['/client/v3/rooms/${Uri.encodeComponent(roomId)}/members'] =
        (_) => {
          'chunk': [
            for (final event in courseState('join'))
              if (event.type == EventTypes.RoomMember)
                {...event.toJson(), 'room_id': roomId},
          ],
        };
  });

  tearDown(() => client.dispose());

  group('tapping the invite', () {
    late BuildContext context;

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (c, _) {
                  context = c;
                  return const Scaffold();
                },
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapInvite(WidgetTester tester) async {
      SpaceTapUtil.onInviteTap(context, client.getRoomById(roomId)!);
      await tester.pumpAndSettle();
    }

    testWidgets('does not ask while the code join is still running', (
      tester,
    ) async {
      await open(tester);
      late Future<void> join;
      await tester.runAsync(() async {
        join = startCodeJoin();
        await syncInvite();
        await joinAccepted.future;
        await pumpEventQueue();
      });

      await tapInvite(tester);
      final prompts = find.text(l10n.youreInvited).evaluate().length;
      await tester.runAsync(() async {
        await syncJoin();
        await join;
      });

      expect(prompts, 0);
    });

    testWidgets('asks when the learner left the course and is invited back', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() async {
        await joinWithCode();
        await syncLeave();
        await syncInvite();
      });

      await tapInvite(tester);

      expect(find.text(l10n.youreInvited), findsOneWidget);
    });

    testWidgets('asks when the code join failed after the server invited', (
      tester,
    ) async {
      api.api['POST']!['/client/v3/rooms/${Uri.encodeComponent(roomId)}/join'] =
          (_) => {'errcode': 'M_UNKNOWN', 'error': 'Internal server error'};
      await open(tester);
      await tester.runAsync(() async {
        await syncInvite();
        await startCodeJoin();
      });

      await tapInvite(tester);

      expect(find.text(l10n.youreInvited), findsOneWidget);
    });
  });

  group('the invite notification', () {
    Future<int> shownFor() async {
      final plugin = _RecordingPlugin();
      await pushHelper(
        PushNotification(
          devices: const [],
          roomId: roomId,
          eventId: '\$invite',
          sender: teacher,
          type: EventTypes.RoomMember,
          content: {'membership': 'invite'},
        ),
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: plugin,
      );
      return plugin.shown;
    }

    test('is not shown while the code join is still running', () async {
      final join = startCodeJoin();
      await syncInvite();
      await joinAccepted.future;
      await pumpEventQueue();

      final shown = await shownFor();
      await syncJoin();
      await join;

      expect(shown, 0);
    });

    test('is not shown when it arrives after the code join', () async {
      await joinWithCode();

      expect(await shownFor(), 0);
    });

    test('is shown for a course joined without its code', () async {
      // An accepted request to join: the app joins by itself, and the push that
      // says so can arrive after.
      code = 'xyz9876';
      await syncInvite();
      await syncJoin();

      expect(await shownFor(), 1);
    });

    test('is shown when the learner left and is invited back', () async {
      await joinWithCode();
      await syncLeave();
      await syncInvite();

      expect(await shownFor(), 1);
    });
  });
  group('the invite notification text', () {
    /// The push as a phone gets it: no content, so the app reads the invite
    /// itself. The code join is recorded as an answered request to join, as
    /// the app records it in the learner's account.
    Future<String?> bodyFor({String? reason}) async {
      client.accountData[PangeaEventTypes.knockedRooms] = BasicEvent(
        type: PangeaEventTypes.knockedRooms,
        content: {
          'knocked_room_ids': <String>[],
          'accepted_invite_room_ids': [roomId],
        },
      );
      api.api['GET']!['/client/v3/rooms/${Uri.encodeComponent(roomId)}/event/${Uri.encodeComponent('\$reinvite')}'] =
          (_) => {
            'type': EventTypes.RoomMember,
            'state_key': me,
            'sender': teacher,
            'event_id': '\$reinvite',
            'room_id': roomId,
            'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
            'content': {'membership': 'invite', 'reason': ?reason},
          };
      final plugin = _RecordingPlugin();
      await pushHelper(
        PushNotification(
          devices: const [],
          roomId: roomId,
          eventId: '\$reinvite',
        ),
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: plugin,
      );
      expect(plugin.shown, 1);
      return plugin.body;
    }

    test(
      'does not call a teacher\'s invite back an accepted request',
      () async {
        await joinWithCode();
        await syncLeave();
        await syncInvite();

        expect(await bodyFor(), isNot(l10n.knockAccepted));
      },
    );

    test('says a new request to join was accepted', () async {
      await joinWithCode();
      await syncLeave();
      await syncInvite();

      expect(await bodyFor(reason: 'invite_on_knock'), l10n.knockAccepted);
    });
  });
}

class _RecordingPlugin implements FlutterLocalNotificationsPlugin {
  int shown = 0;
  String? body;

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails, {
    String? payload,
  }) async {
    shown++;
    this.body = body;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
