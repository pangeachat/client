import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';

class _FakeMatrix implements MatrixState {
  @override
  final ValueNotifier<call_ui.CallSession?> activeCall = ValueNotifier(null);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrix';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Taps Call Pangea Bot with the real engine on a phone whose WebRTC plugin
/// answers as the test says. A refused microphone (client#10264) is explained
/// and not reported; any other failure keeps its message and its report.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const webrtc = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final sentry = SentryCaptureHarness();

  late Client client;
  late ActivityCallFinisher finisher;
  late L10n l10n;
  late Room room;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('bot_call_mic');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    // Plugins this machine does not have: livekit's, and the sound a call
    // ends with.
    for (final channel in const [
      'livekit_client',
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (call) async => null,
      );
    }
    for (final channel in const [
      'FlutterWebRTC.Event',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockStreamHandler(
        EventChannel(channel),
        MockStreamHandler.inline(onListen: (arguments, events) {}),
      );
    }
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'BOT_NAME': '@bot:x', 'SYNAPSE_URL': 'https://example.com'},
    );
    l10n = await lookupL10n(const Locale('en'));
    MatrixState.pangeaController = FakePangeaController();
    client = await getTestClient();
    finisher = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => true,
    )..start();

    room = Room(id: '!session:x', client: client, membership: Membership.join);
    var event = 0;
    void put(String type, Map<String, dynamic> content) => room.setState(
      Event(
        type: type,
        stateKey: '',
        content: content,
        eventId: '\$e${event++}',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 12, 23),
        room: room,
      ),
    );
    put(PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': 'hard',
    });
    put(
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        'a': ActivityRoleModel(id: 'a', userId: client.userID!, role: 'A'),
        'b': ActivityRoleModel(id: 'b', userId: '@bot:x', role: 'B'),
      }).toJson(),
    );
  });
  tearDownAll(() {
    finisher.dispose();
    return client.dispose(closeDatabase: true);
  });

  setUp(() {
    sentry.events.clear();
    return sentry.init();
  });
  tearDown(sentry.close);

  Future<void> callBot(WidgetTester tester, String microphoneError) async {
    messenger.setMockMethodCallHandler(webrtc, (call) async {
      if (call.method != 'getUserMedia') return null;
      throw PlatformException(code: 'getUserMedia', message: microphoneError);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(webrtc, null));
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(),
        child: MaterialApp(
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
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.activityCallPangeaBot));
    // The failed call closes and saves in real time, a step per turn.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  // What flutter_webrtc 1.6.0 sends when the learner has refused.
  for (final (platform, error) in [
    ('Android', 'getUserMedia(): DOMException, NotAllowedError'),
    ('iOS', 'NotAllowedError'),
  ]) {
    testWidgets('a microphone refused on $platform: says it is off and how to '
        'turn it on, reports nothing', (tester) async {
      await callBot(tester, error);

      expect(find.text(l10n.recordingMicrophoneOffTitle), findsOneWidget);
      expect(find.text(l10n.botCallMicrophoneOffApp), findsOneWidget);
      expect(find.text(l10n.settings), findsOneWidget);
      expect(find.text(l10n.botCallUnavailable), findsNothing);
      expect(BotCallSession.active.value, isNull);
      await tester.runAsync(() => sentry.expectNoReport(() {}));
      expect(sentry.events, hasLength(1), reason: 'only the sentinel');
    });
  }

  testWidgets('a microphone that fails to open for another reason keeps its '
      'message and its report', (tester) async {
    await callBot(tester, 'NotReadableError: Could not start audio source');

    expect(find.text(l10n.botCallUnavailable), findsOneWidget);
    expect(find.text(l10n.recordingMicrophoneOffTitle), findsNothing);
    expect(sentry.events, hasLength(1));
    expect('${sentry.events.single.throwable}', contains('NotReadableError'));
  });
}
