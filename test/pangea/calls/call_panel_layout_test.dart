import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' as matrix;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';

/// Nothing here places a call -- both tests render a session that never
/// leaves its opening state, so the service only has to exist. Copied
/// verbatim from `call_mini_tile_test.dart`'s own stubs for the same reason.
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
  final List<PcmChunk> discardedChunks = [];

  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}

  @override
  void discarded(PcmChunk chunk) => discardedChunks.add(chunk);

  @override
  Future<bool> close() async => true;
}

/// A live call's name and timer are never squeezed out of sight: the avatar
/// gives up its space first, hosted under an activity's goal header or not.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    // Both the notice and the gold button draw text through the app's real
    // L10n/theme machinery, which needs the same environment bootstrap
    // `call_mini_tile_test.dart` uses for the same call UI.
    final tempDir = await Directory.systemTemp.createTemp('call_panel_layout');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': 'pangeabot',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
    // The generated L10n loads deferred, so an un-preloaded locale leaves
    // `Localizations` rendering an empty placeholder and nothing to assert on.
    await lookupL10n(const Locale('en'));
  });

  late CallSession session;

  Future<CallSession> aSession() async {
    final client = matrix.Client(
      'call-panel-layout-test',
      httpClient: matrix.FakeMatrixApi(),
      database: await matrix.MatrixSdkDatabase.init(
        'call-panel-layout-test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.login(
      matrix.LoginType.mLoginPassword,
      token: 'abcd',
      identifier: matrix.AuthenticationUserIdentifier(
        user: '@test:fakeServer.notExisting',
      ),
      deviceId: 'GHTYAJCE',
    );
    await client.abortSync();
    return CallSession.start(
      room: matrix.Room(id: '!r:server', client: client),
      video: false,
      callService: _StubCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      mediaOverride: _StubMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
  }

  // Built in setUp, never inside a test body: `testWidgets` runs its body in a
  // fake-async zone, and the database and login here are real I/O that would
  // never complete there. Mirrors `call_mini_tile_test.dart`.
  setUp(() async => session = await aSession());
  tearDown(() {
    session.dispose();
    MatrixState.pangeaController = FakePangeaController();
  });

  /// Mounts [CallPanel] at [size], with [inset] standing in for an activity's
  /// floating goal header, behind a real router as the other panel tests do.
  Future<void> pumpAt(WidgetTester tester, Size size, double inset) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (context, state) =>
              CallPanel(session: session, contentTopInset: inset),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The name and the timer/status line are laid out whole, below the header,
  /// above the recording notice: never clipped or scrolled out of sight.
  void expectEssentialsVisible(WidgetTester tester, double inset) {
    final panel = tester.getRect(find.byType(CallPanel));
    final l10n = L10n.of(tester.element(find.byType(CallPanel)));
    final notice = tester.getRect(find.text(l10n.callTranscriptSharedNotice));
    for (final text in [
      session.room.getLocalizedDisplayname(),
      callStatusLine(l10n, session),
    ]) {
      final finder = find.text(text);
      expect(finder, findsOneWidget, reason: text);
      final rect = tester.getRect(finder);
      expect(rect.top, greaterThanOrEqualTo(panel.top + inset), reason: text);
      expect(rect.bottom, lessThanOrEqualTo(notice.top), reason: text);
    }
    expect(tester.takeException(), isNull);
  }

  for (final (name, size, inset) in [
    (
      'hosted under an activity header, 600 px tall',
      const Size(820, 600),
      170.0,
    ),
    (
      'hosted under an activity header, phone size',
      const Size(390, 640),
      170.0,
    ),
    ('an ordinary DM call', const Size(820, 600), 0.0),
  ]) {
    testWidgets('$name: the name and the timer stay visible', (tester) async {
      MatrixState.pangeaController = FakePangeaController(subscribed: false);
      await pumpAt(tester, size, inset);
      expectEssentialsVisible(tester, inset);
    });
  }
}
