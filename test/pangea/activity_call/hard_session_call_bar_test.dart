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
