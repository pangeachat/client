import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/bot_call/bot_call_recording.dart';
import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import '../get_test_client.dart';

class _Engine extends LiveVoiceEngine {
  final _events = StreamController<VoiceEvent>.broadcast(sync: true);
  final _connection = StreamController<VoiceConnection>.broadcast(sync: true);

  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {}
  @override
  void send(Map<String, dynamic> event) {}
  @override
  void setMuted(bool muted) {}
  @override
  Future<void> hangUp() async {}
  @override
  Stream<VoiceEvent> get events => _events.stream;
  @override
  Stream<VoiceConnection> get connection => _connection.stream;
  @override
  Future<double?> micLevel() async => null;
  @override
  Future<double?> botLevel() async => null;
  @override
  AudioTrack? get micTrack => null;
  @override
  AudioTrack? get botTrack => null;
}

/// Takes the grant and connects, as a real call does.
class _ConnectingEngine extends _Engine {
  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {
    await negotiate('offer');
    _connection.add(VoiceConnection.connected);
  }
}

/// A recorder whose stop takes as long as the test says.
class _SlowRecording extends BotCallRecording {
  final stopped = Completer<BotCallRecordingResult?>();

  @override
  Future<BotCallRecordingResult?> stop() => stopped.future;
}

class _StubCalls extends CallService {
  _StubCalls(super.client);
}

class _StubMedia extends CallMedia {
  @override
  Future<void> connect(CallToken grant, {required bool video}) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> dispose() async {}
}

class _NullSink implements CallAudioSink {
  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}

  @override
  void discarded(PcmChunk chunk) {}

  @override
  Future<bool> close() async => true;
}

/// A chat request from the partner; accepting it joins, as a real join
/// files the chat as a direct chat with them, without a server.
class _InvitedRoom extends Room {
  _InvitedRoom({required super.id, required super.client})
    : super(membership: Membership.invite);

  bool joined = false;

  @override
  Future<void> join({bool leaveIfNotFound = true}) async {
    joined = true;
    membership = Membership.join;
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        '@partner:x': [id],
      },
    );
  }
}

/// A partner who has finished is never called (a call would earn them
/// nothing); this learner is offered "I'm done" instead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late ActivityCallFinisher finisher;
  late L10n l10n;
  var counter = 0;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('hard_call_bar');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // A call's start and end play cues; no sound here.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in const [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (call) async => null,
      );
    }
    messenger.setMockStreamHandler(
      const EventChannel('xyz.luan/audioplayers.global/events'),
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'BOT_NAME': '@bot:x', 'SYNAPSE_URL': 'https://example.com'},
    );
    l10n = await lookupL10n(const Locale('en'));
    client = await getTestClient();
    finisher = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => true,
    )..start();
  });
  tearDownAll(() {
    finisher.dispose();
    return client.dispose(closeDatabase: true);
  });

  void put(Room room, String type, Map<String, dynamic> content) =>
      room.setState(
        Event(
          type: type,
          stateKey: '',
          content: content,
          eventId: '\$e${counter++}',
          senderId: client.userID!,
          originServerTs: DateTime(2026, 12, 3),
          room: room,
        ),
      );

  // A direct chat with [peer] that this account has joined, [peer] in it
  // as [membership].
  Room dmWith(
    String peer,
    String id,
    Membership membership, {
    bool opened = true,
  }) {
    final room = Room(id: id, client: client, membership: Membership.join);
    // An opened chat keeps its members in memory, where this sets them; one
    // never opened is read from the store, which only real I/O reaches.
    room.partial = !opened;
    room.setState(
      Event(
        type: EventTypes.RoomMember,
        stateKey: peer,
        content: {'membership': membership.name},
        eventId: '\$e${counter++}',
        senderId: peer,
        originServerTs: DateTime(2026, 12, 3),
        room: room,
      ),
    );
    client.rooms.add(room);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        peer: [id],
      },
    );
    return room;
  }

  // A Hard session this account plays with [partner] seated.
  Room session(String id, {String partner = '@partner:x'}) {
    final room = Room(id: id, client: client, membership: Membership.join);
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(id: 'b', userId: partner, role: 'B'),
      }).toJson(),
    );
    return room;
  }

  Widget bar(Room room, {PeerMembership membershipOf = loadedMembership}) =>
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: HardSessionCallBar(
            room: room,
            calls: ValueNotifier<call_ui.CallSession?>(null),
            membershipOf: membershipOf,
          ),
        ),
      );

  // Lets the bar's reads of the store, real I/O the fake clock does not run,
  // finish, then settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  test('the call-a-friend search keeps people by name or user id, ignoring '
      'case, and everyone when nothing is typed', () {
    final room = Room(id: '!friends:x', client: client);
    User user(String id, String name) =>
        User(id, room: room, displayName: name, membership: 'join');
    final people = [
      user('@ana:x', 'Ana'),
      user('@ben:x', 'Ben'),
      user('@carla:x', 'Carla'),
    ];
    List<String> ids(String typed) =>
        peopleMatching(people, typed).map((u) => u.id).toList();

    expect(ids(''), ['@ana:x', '@ben:x', '@carla:x']);
    expect(ids('  '), ['@ana:x', '@ben:x', '@carla:x']);
    expect(ids('BE'), ['@ben:x']);
    expect(ids('@carla'), ['@carla:x']);
    expect(ids('an'), ['@ana:x']);
    expect(ids('zzz'), isEmpty);
  });

  testWidgets('partner finished, my seat not: no call button, "I\'m done" '
      'offered', (tester) async {
    final room = Room(
      id: '!session:x',
      client: client,
      membership: Membership.join,
    );
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(
          id: 'b',
          userId: '@partner:x',
          role: 'B',
          finishedAt: DateTime(2026, 12, 3, 10),
        ),
      }).toJson(),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: HardSessionCallBar(
            room: room,
            calls: ValueNotifier<call_ui.CallSession?>(null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HardSessionCallBar), findsOneWidget);

    expect(find.text(l10n.activityCallPartner), findsNothing);
    expect(find.text(l10n.activityCallAgain), findsNothing);
    expect(find.text(l10n.activityCallAFriend), findsNothing);
    expect(find.text(l10n.activityCallImDone), findsOneWidget);
  });

  group('while this session\'s call is live', () {
    // A live call played for '!session2:x', built outside any test body: its
    // client and database are real I/O.
    late call_ui.CallSession liveCall;
    setUp(() async {
      liveCall = call_ui.CallSession.start(
        room: Room(id: '!dm:x', client: client),
        video: false,
        callService: _StubCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        activityRoomId: '!session2:x',
        mediaOverride: _StubMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
    });
    tearDown(() => liveCall.dispose());

    // Minimized, the session's own screen is in view under the docked tile:
    // while its call is live, no other call is offered there.
    testWidgets('no call is offered while this session\'s call is live; the '
        'offer is back once it is over', (tester) async {
      final room = Room(
        id: '!session2:x',
        client: client,
        membership: Membership.join,
      );
      put(room, PangeaEventTypes.activityPlan, {
        'activity_id': 'act',
        'play_level': 'hard',
      });
      put(
        room,
        PangeaEventTypes.activityRole,
        ActivityRolesModel({
          'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
          'b': ActivityRoleModel(id: 'b', userId: '@partner:x', role: 'B'),
        }).toJson(),
      );
      // The two can call: a direct chat both have joined.
      final dm = dmWith('@partner:x', '!dm2:x', Membership.join);
      addTearDown(() => client.rooms.remove(dm));
      final calls = ValueNotifier<call_ui.CallSession?>(liveCall);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: HardSessionCallBar(room: room, calls: calls),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.activityCallPartner), findsNothing);
      expect(find.text(l10n.activityCallAgain), findsNothing);
      expect(find.text(l10n.activityCallAFriend), findsNothing);

      calls.value = null;
      await tester.pumpAndSettle();
      expect(find.text(l10n.activityCallPartner), findsOneWidget);
    });
  });

  // A coursemate who joined the open seat calls through a direct chat both
  // have joined; without one, the bar sends a chat request, and the call
  // button appears once the other person accepts it (#10184).
  testWidgets('a partner with no chat both have joined: "Send chat request", '
      'then "Chat request sent", then Call once they accept', (tester) async {
    final room = Room(
      id: '!session5:x',
      client: client,
      membership: Membership.join,
    );
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(id: 'b', userId: '@partner:x', role: 'B'),
      }).toJson(),
    );
    // The bug's own case: a joined direct chat the partner has left.
    final left = dmWith('@partner:x', '!left:x', Membership.leave);
    addTearDown(() => client.rooms.remove(left));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: HardSessionCallBar(
            room: room,
            calls: ValueNotifier<call_ui.CallSession?>(null),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.text(l10n.activityCallPartner), findsNothing);
    expect(find.text(l10n.activityCallSendChatRequest), findsOneWidget);

    // The request sent: a new direct chat the partner is invited to.
    client.rooms.remove(left);
    final asked = dmWith(
      '@partner:x',
      '!asked:x',
      Membership.invite,
      opened: false,
    );
    addTearDown(() => client.rooms.remove(asked));
    // The new chat arrives in a sync, as created rooms do.
    client.onSync.add(
      SyncUpdate(
        nextBatch: 'asked',
        rooms: RoomsUpdate(join: {asked.id: JoinedRoomUpdate()}),
      ),
    );
    await settle(tester);
    expect(find.text(l10n.activityCallSendChatRequest), findsNothing);
    expect(find.text(l10n.activityCallPartner), findsNothing);
    final sent = tester.widget<ActivitySessionCTAButton>(
      find.widgetWithText(
        ActivitySessionCTAButton,
        l10n.activityCallChatRequestSent,
      ),
    );
    expect(sent.onPressed, isNull);

    // They accept: the call button appears without leaving the screen. Their
    // join comes by sync into a chat never opened, which keeps it out of
    // memory, where "invited" was read before (#10184).
    await tester.runAsync(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'accepted',
          rooms: RoomsUpdate(
            join: {
              asked.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.RoomMember,
                      stateKey: '@partner:x',
                      content: {'membership': 'join'},
                      eventId: '\$e${counter++}',
                      senderId: '@partner:x',
                      originServerTs: DateTime(2026, 12, 3),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );
    expect(
      asked
          .getState(EventTypes.RoomMember, '@partner:x')
          ?.content['membership'],
      'invite',
    );
    await settle(tester);
    expect(find.text(l10n.activityCallChatRequestSent), findsNothing);
    expect(find.text(l10n.activityCallPartner), findsOneWidget);
  });

  // Which syncs can change the partner's chats: a chat with them joined or
  // invited to, one of their chats left, or the list of direct chats.
  test('a sync touches the partner\'s chats only through a chat with them, '
      'a chat with them left, or m.direct', () {
    final asked = dmWith('@partner:x', '!asked9:x', Membership.invite);
    addTearDown(() => client.rooms.remove(asked));
    final other = Room(id: '!other9:x', client: client);
    client.rooms.add(other);
    addTearDown(() => client.rooms.remove(other));
    final theirs = Room(
      id: '!theirs9:x',
      client: client,
      membership: Membership.invite,
    );
    theirs.setState(
      Event(
        type: EventTypes.RoomMember,
        stateKey: client.userID!,
        content: {'membership': 'invite', 'is_direct': true},
        eventId: '\$e${counter++}',
        senderId: '@partner:x',
        originServerTs: DateTime(2026, 12, 3),
        room: theirs,
      ),
    );
    client.rooms.add(theirs);
    addTearDown(() => client.rooms.remove(theirs));
    bool touches(SyncUpdate u) => syncTouchesPeerChat(
      client,
      u,
      '@partner:x',
      peerRooms: {asked.id, '!gone9:x'},
    );

    expect(touches(SyncUpdate(nextBatch: 'n')), isFalse);
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(join: {other.id: JoinedRoomUpdate()}),
        ),
      ),
      isFalse,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(join: {asked.id: JoinedRoomUpdate()}),
        ),
      ),
      isTrue,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(invite: {theirs.id: InvitedRoomUpdate()}),
        ),
      ),
      isTrue,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(leave: {'!gone9:x': LeftRoomUpdate()}),
        ),
      ),
      isTrue,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(leave: {'!unrelated9:x': LeftRoomUpdate()}),
        ),
      ),
      isFalse,
    );
    expect(
      touches(
        SyncUpdate(
          nextBatch: 'n',
          accountData: [BasicEvent(type: 'm.direct', content: {})],
        ),
      ),
      isTrue,
    );
  });

  // The partner sent the request first: the button says so, and tapping it
  // accepts their request, after which they can be called.
  testWidgets('a chat request the partner sent first: "Accept chat '
      'request"; tapping it accepts, then Call', (tester) async {
    final room = session('!session7:x');
    final theirs = _InvitedRoom(id: '!theirs7:x', client: client);
    // Opened, so its members are read from memory, where this sets them.
    theirs.partial = false;
    theirs.setState(
      Event(
        type: EventTypes.RoomMember,
        stateKey: client.userID!,
        content: {'membership': 'invite', 'is_direct': true},
        eventId: '\$e${counter++}',
        senderId: '@partner:x',
        originServerTs: DateTime(2026, 12, 3),
        room: theirs,
      ),
    );
    theirs.setState(
      Event(
        type: EventTypes.RoomMember,
        stateKey: '@partner:x',
        content: {'membership': 'join'},
        eventId: '\$e${counter++}',
        senderId: '@partner:x',
        originServerTs: DateTime(2026, 12, 3),
        room: theirs,
      ),
    );
    client.rooms.add(theirs);
    addTearDown(() => client.rooms.remove(theirs));
    await tester.pumpWidget(bar(room));
    await settle(tester);
    expect(find.text(l10n.activityCallAcceptChatRequest), findsOneWidget);
    expect(find.text(l10n.activityCallSendChatRequest), findsNothing);
    expect(find.text(l10n.activityCallPartner), findsNothing);

    await tester.tap(find.text(l10n.activityCallAcceptChatRequest));
    await settle(tester);
    expect(theirs.joined, isTrue);
    expect(find.text(l10n.activityCallAcceptChatRequest), findsNothing);
    expect(find.text(l10n.activityCallPartner), findsOneWidget);
  });

  // The bar reads the partner's chats on open and then only on a sync that
  // can change them, so an open Hard session adds no work to other syncs.
  testWidgets('a sync not touching a chat with the partner reads nothing; '
      'their join in the chat does, and Call appears', (tester) async {
    final room = session('!session8:x');
    final other = Room(id: '!other8:x', client: client);
    client.rooms.add(other);
    addTearDown(() => client.rooms.remove(other));
    final asked = dmWith('@partner:x', '!asked8:x', Membership.invite);
    addTearDown(() => client.rooms.remove(asked));
    var reads = 0;
    final firstRead = Completer<void>();
    await tester.pumpWidget(
      bar(
        room,
        membershipOf: (r, u) async {
          reads++;
          await firstRead.future;
          return loadedMembership(r, u);
        },
      ),
    );
    // A sync while the first read is under way reads nothing more.
    await settle(tester);
    expect(reads, 1);
    client.onSync.add(SyncUpdate(nextBatch: 'opening'));
    await tester.pump();
    firstRead.complete();
    await settle(tester);
    expect(find.text(l10n.activityCallChatRequestSent), findsOneWidget);
    expect(reads, 1);

    client.onSync.add(
      SyncUpdate(
        nextBatch: 'elsewhere',
        rooms: RoomsUpdate(
          join: {other.id: JoinedRoomUpdate(), room.id: JoinedRoomUpdate()},
        ),
      ),
    );
    client.onSync.add(SyncUpdate(nextBatch: 'empty'));
    await settle(tester);
    expect(reads, 1);

    await tester.runAsync(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'accepted8',
          rooms: RoomsUpdate(
            join: {
              asked.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.RoomMember,
                      stateKey: '@partner:x',
                      content: {'membership': 'join'},
                      eventId: '\$e${counter++}',
                      senderId: '@partner:x',
                      originServerTs: DateTime(2026, 12, 3),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );
    await settle(tester);
    expect(reads, 2);
    expect(find.text(l10n.activityCallPartner), findsOneWidget);
  });

  // A read that fails is not a read: the next sync, even one not touching
  // a chat with the partner, tries again.
  testWidgets('after a failed read, the next sync reads again and the button '
      'appears', (tester) async {
    final room = session('!session10:x');
    final asked = dmWith('@partner:x', '!asked10:x', Membership.invite);
    addTearDown(() => client.rooms.remove(asked));
    var reads = 0;
    await tester.pumpWidget(
      bar(
        room,
        membershipOf: (r, u) {
          reads++;
          if (reads == 1) throw Exception('store unavailable');
          return loadedMembership(r, u);
        },
      ),
    );
    await settle(tester);
    expect(reads, 1);
    expect(find.byType(ActivitySessionCTAButton), findsNothing);

    client.onSync.add(SyncUpdate(nextBatch: 'unrelated10'));
    await settle(tester);
    expect(reads, 2);
    expect(find.text(l10n.activityCallChatRequestSent), findsOneWidget);
  });

  testWidgets('no bot call is offered while this session\'s bot call is '
      'live; the offer is back once it is over', (tester) async {
    final room = Room(
      id: '!session3:x',
      client: client,
      membership: Membership.join,
    );
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(id: 'b', userId: '@bot:x', role: 'B'),
      }).toJson(),
    );
    BotCallSession.active.value = BotCallSession.forTest(
      '!session3:x',
      finisher,
      _Engine(),
    );
    addTearDown(() => BotCallSession.active.value = null);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: HardSessionCallBar(
            room: room,
            calls: ValueNotifier<call_ui.CallSession?>(null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.activityCallPangeaBot), findsNothing);
    expect(find.text(l10n.activityCallAgain), findsNothing);

    BotCallSession.active.value = null;
    await tester.pumpAndSettle();
    expect(find.text(l10n.activityCallPangeaBot), findsOneWidget);
  });

  // The session looks finishing from the moment a bot call is hung up: not
  // once its recorder has stopped and the finisher has been told.
  testWidgets('right after a bot call hangs up, before its recorder has '
      'stopped, no call is offered and the session is saving', (tester) async {
    final room = Room(
      id: '!session4:x',
      client: client,
      membership: Membership.join,
    );
    // In the account's rooms, as a joined session is: the finisher keeps
    // only a session it can see.
    client.rooms.add(room);
    addTearDown(() => client.rooms.remove(room));
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(id: 'b', userId: '@bot:x', role: 'B'),
      }).toJson(),
    );
    // Hanging up plays the call's end cue through a per-player event
    // channel no test can name: the missing audio plugin is the test
    // machine's, not the code's, and is the only error let through.
    final reportError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exception is MissingPluginException) return;
      reportError?.call(details);
    };
    addTearDown(() => FlutterError.onError = reportError);
    final recording = _SlowRecording();
    final call = BotCallSession.forTest(
      '!session4:x',
      finisher,
      _ConnectingEngine(),
      recording: recording,
      grant: (offer, refund) async => const BotCallGrant(
        answerSdp: 'answer',
        callId: 'call_hang',
        ledgerId: 'ledger_hang',
        maxSeconds: 300,
      ),
    );
    BotCallSession.active.value = call;
    addTearDown(() => BotCallSession.active.value = null);
    await tester.runAsync(call.controller.start);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              HardSessionCallBar(
                room: room,
                calls: ValueNotifier<call_ui.CallSession?>(null),
              ),
              CallSavingGap(
                room: room,
                builder: (context, saving) =>
                    Text(saving ? 'header: saving' : 'header: open'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('header: open'), findsOneWidget);

    await tester.runAsync(() async {
      unawaited(call.hangUp());
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(recording.stopped.isCompleted, isFalse);
    expect(find.text(l10n.activityCallPangeaBot), findsNothing);
    expect(find.text(l10n.activityCallSaving), findsOneWidget);
    expect(find.text('header: saving'), findsOneWidget);

    recording.stopped.complete(null);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
