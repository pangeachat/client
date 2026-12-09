import 'dart:io';
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' as matrix;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_header_card.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_header_overlay.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';

/// Nothing here places a call — both views are rendered from a session that
/// never leaves its opening state, so the service only has to exist.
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
  /// Chunks the recorder set aside because a sibling device was recording the
  /// same stretch. Kept rather than dropped, because dropping them is the very
  /// loss [CallAudioSink.discarded] exists to close: a sink that forgets a
  /// discard leaves the chunk in no count at all, and nothing downstream can
  /// then tell a correct discard from a wrong one. A fake that answered `{}`
  /// would be modelling the bug rather than the sink.
  final List<PcmChunk> discardedChunks = [];

  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}

  @override
  void discarded(PcmChunk chunk) => discardedChunks.add(chunk);

  @override
  // True: a sink holding nothing has nothing outstanding, so everything it was
  // given did settle. Returning false here would tell the one caller that
  // publishes a transcript that this half is knowingly short of what was said.
  // Discards do not change that: they were set aside on purpose, so they are
  // not outstanding work.
  Future<bool> close() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    // Both views draw an Avatar, which reads BotName.byEnvironment.
    final tempDir = await Directory.systemTemp.createTemp('call_mini_tile');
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
    MatrixState.pangeaController = FakePangeaController();
    // The generated L10n loads deferred, so an un-preloaded locale leaves
    // `Localizations` rendering an empty placeholder and nothing to assert on.
    await lookupL10n(const Locale('en'));
  });

  late CallSession session;

  Future<CallSession> aSession({String? activityRoomId}) async {
    final client = matrix.Client(
      'call-mini-tile-test',
      httpClient: matrix.FakeMatrixApi(),
      database: await matrix.MatrixSdkDatabase.init(
        'call-mini-tile-test',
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
      activityRoomId: activityRoomId,
      mediaOverride: _StubMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
  }

  // Built in setUp, never inside a test body: `testWidgets` runs its body in a
  // fake-async zone, and the database and login here are real I/O that would
  // never complete there.
  setUp(() async => session = await aSession());
  tearDown(() => session.dispose());

  Future<void> pumpCallUi(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The call floats over whatever the learner is looking at, and on web with
  // the semantics tree on (staging forces it via ENABLE_SEMANTICS) the browser
  // dispatches a click from the `flt-semantics` element under the cursor
  // rather than from Flutter's hit test. Without an opaque node of its own the
  // bar is not a container boundary: the page's nodes end up nested INSIDE the
  // bar's and therefore on top of it, so a tap on the bar pressed the button
  // it was covering and a tap anywhere else on the page expanded the call
  // (#8681). A widget test cannot exercise the DOM, so these lock the one
  // property the fix rests on.
  testWidgets('the minimized bar is opaque to hit testing', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpCallUi(tester, CallMiniTile(session: session, onOpen: () {}));

    expect(
      tester.getSemantics(find.byType(CallMiniTile)).hitTestBehavior,
      ui.SemanticsHitTestBehavior.opaque,
      reason: 'without this the bar can be clicked through on web',
    );
    // The bar absorbing the page's clicks must not cost it its own controls:
    // they are children of the opaque node, and children still get theirs.
    expect(
      find.bySemanticsLabel(
        L10n.of(tester.element(find.byType(CallMiniTile))).callHangUp,
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  // The expanded panel covers the whole app in fullscreen and the chat pane
  // otherwise, and its dark Material publishes no node of its own -- so it had
  // the same hole as the bar, one tap away from it.
  testWidgets('the expanded panel is opaque to hit testing', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpCallUi(tester, CallPanel(session: session));

    expect(
      tester.getSemantics(find.byType(CallPanel)).hitTestBehavior,
      ui.SemanticsHitTestBehavior.opaque,
      reason: 'without this the call screen can be clicked through on web',
    );
    handle.dispose();
  });

  // One order for every call in the app: camera, mute, hang up last.
  testWidgets("a direct-chat call's controls are camera, mute, then hang up "
      'last', (tester) async {
    await pumpCallUi(tester, CallPanel(session: session));
    double x(IconData icon) => tester.getCenter(find.byIcon(icon)).dx;
    expect(x(Icons.videocam_off), lessThan(x(Icons.mic)));
    expect(x(Icons.mic), lessThan(x(Icons.call_end)));
  });

  group('a call played for an activity', () {
    late CallSession activityCall;
    setUp(
      () async =>
          activityCall = await aSession(activityRoomId: '!activity:server'),
    );
    tearDown(() => activityCall.dispose());

    // Minimized from the control row, next to Mute and Hang up, never from
    // a top bar; never full screen. A direct-chat call keeps its top bar.
    testWidgets('its panel minimizes from the control row and has no full '
        "screen; a direct-chat call's panel is unchanged", (tester) async {
      final handle = tester.ensureSemantics();
      // On a screen with no goals header to dock under, minimizing would
      // show nothing new: it is not offered.
      await pumpCallUi(tester, CallPanel(session: activityCall));
      var l10n = L10n.of(tester.element(find.byType(CallPanel)));
      expect(find.byIcon(Icons.expand_more), findsNothing);
      expect(find.text(l10n.callMinimize), findsNothing);

      // On its session's screen, which docks, it is.
      await pumpCallUi(
        tester,
        CallPanel(session: activityCall, canMinimize: true),
      );
      l10n = L10n.of(tester.element(find.byType(CallPanel)));
      // The control and its caption, as every button in the row.
      final minimize = find.byIcon(Icons.expand_more);
      expect(minimize, findsOneWidget);
      expect(find.text(l10n.callMinimize), findsOneWidget);
      expect(
        tester.getCenter(minimize).dy,
        closeTo(tester.getCenter(find.byIcon(Icons.call_end)).dy, 1),
        reason: 'in the control row with Hang up, not at the top',
      );
      expect(find.bySemanticsLabel(l10n.callFullscreen), findsNothing);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      // One order for a call played as an activity: minimize, camera, mute,
      // and hang up last, so the red button is always in the same place.
      double x(IconData icon) => tester.getCenter(find.byIcon(icon)).dx;
      expect(x(Icons.expand_more), lessThan(x(Icons.videocam_off)));
      expect(x(Icons.videocam_off), lessThan(x(Icons.mic)));
      expect(x(Icons.mic), lessThan(x(Icons.call_end)));

      await tester.tap(minimize);
      await tester.pump();
      expect(activityCall.minimized, isTrue);
      activityCall.expand();

      await pumpCallUi(tester, CallPanel(session: session));
      l10n = L10n.of(tester.element(find.byType(CallPanel)));
      expect(find.bySemanticsLabel(l10n.callMinimize), findsOneWidget);
      expect(find.bySemanticsLabel(l10n.callFullscreen), findsOneWidget);
      expect(
        tester.getCenter(find.byIcon(Icons.expand_more)).dy,
        lessThan(tester.getRect(find.byType(CallPanel)).top + 80),
        reason: "a direct-chat call's minimize stays in its top bar",
      );
      handle.dispose();
    });

    // Minimized, the session shows its own screen with the call as one
    // slim tile directly under the goals header, below the page's top bar,
    // collapsed or expanded; tapping the tile brings the panel back.
    testWidgets('minimized, it docks directly under the goals header and '
        'its tile brings the panel back', (tester) async {
      final calls = ValueNotifier<CallSession?>(activityCall);
      final showDropdown = ValueNotifier(false);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            appBar: AppBar(title: const Text('Session')),
            body: ValueListenableBuilder(
              valueListenable: showDropdown,
              builder: (context, open, _) => Stack(
                children: [
                  const Positioned.fill(child: Text('the session')),
                  ActivityGoalHeaderOverlay(
                    showDropdown: open,
                    isComplete: false,
                    onDismiss: () {},
                    collapsed: const SizedBox(key: Key('goals'), height: 64),
                    expanded: const SizedBox(
                      key: Key('goals-open'),
                      height: 240,
                    ),
                    below: DockedCallTile(
                      roomId: '!activity:server',
                      calls: calls,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CallMiniTile), findsNothing);

      activityCall.minimize();
      await tester.pumpAndSettle();
      final tile = find.byType(CallMiniTile);
      expect(tile, findsOneWidget);
      expect(find.text('the session'), findsOneWidget);
      final margin = GoalHeaderConstants.cardMargin(
        tester.element(find.byType(DockedCallTile)),
      );
      // The card as drawn, inside its margin.
      Rect card() => tester.getRect(
        find
            .descendant(
              of: find.byType(ActivityGoalHeaderCard),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      expect(tester.getRect(tile).top, closeTo(card().bottom + margin, 0.5));
      expect(tester.getRect(tile).left, closeTo(card().left, 0.5));
      expect(tester.getRect(tile).right, closeTo(card().right, 0.5));
      expect(
        tester.getRect(tile).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
      );
      expect(
        DockedCallTile.lastHeight.value,
        tester.getRect(tile).height + margin,
        reason: 'the timeline spacer grows by the tile and its margin',
      );

      // The learner opens the goals: the tile moves down with the card.
      showDropdown.value = true;
      await tester.pumpAndSettle();
      expect(tester.getRect(tile).top, closeTo(card().bottom + margin, 0.5));

      showDropdown.value = false;
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(callStatusLine(L10n.of(tester.element(tile)), activityCall)),
      );
      await tester.pumpAndSettle();
      expect(activityCall.minimized, isFalse);
      expect(find.byType(CallMiniTile), findsNothing);
    });

    // The session screen decides whether it docks, and the host and the
    // docked tile read the same session: on the very frame the call is
    // minimized, expanded, the session re-entered, or the goals header
    // removed, exactly one call UI is on screen.
    testWidgets('on every frame of every change exactly one call UI shows', (
      tester,
    ) async {
      final calls = ValueNotifier<CallSession?>(activityCall);
      Future<void> pumpScreen({required bool open, required bool docks}) =>
          tester.pumpWidget(
            MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: open
                    ? Stack(
                        children: [
                          ChatCallHost(
                            roomId: '!activity:server',
                            docksUnderGoals: docks,
                            calls: calls,
                          ),
                          if (docks)
                            ActivityGoalHeaderOverlay(
                              showDropdown: false,
                              isComplete: false,
                              onDismiss: () {},
                              collapsed: const SizedBox(height: 64),
                              expanded: const SizedBox(height: 240),
                              below: DockedCallTile(
                                roomId: '!activity:server',
                                calls: calls,
                              ),
                            ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          );
      int callUis() =>
          find.byType(CallPanel).evaluate().length +
          find.byType(CallMiniTile).evaluate().length;

      // Settled once, so the app's localizations are loaded; every change
      // below is checked on its own single frame.
      await pumpScreen(open: true, docks: true);
      await tester.pumpAndSettle();
      expect(callUis(), 1);
      expect(find.byType(CallPanel), findsOneWidget);

      activityCall.minimize();
      await tester.pump();
      expect(callUis(), 1, reason: 'the frame it is minimized');
      expect(find.byType(CallMiniTile), findsOneWidget);

      // Leaving and coming back (still minimized): the tile on the first
      // frame back.
      await pumpScreen(open: false, docks: true);
      await tester.pump();
      expect(callUis(), 0);
      await pumpScreen(open: true, docks: true);
      expect(callUis(), 1, reason: 'the first frame of the re-entered screen');
      expect(find.byType(CallMiniTile), findsOneWidget);

      // The goals header goes while it is minimized: its panel, same frame.
      await pumpScreen(open: true, docks: false);
      expect(callUis(), 1, reason: 'the frame the header is gone');
      expect(find.byType(CallPanel), findsOneWidget);

      await pumpScreen(open: true, docks: true);
      expect(callUis(), 1);
      activityCall.expand();
      await tester.pump();
      expect(callUis(), 1, reason: 'the frame it is expanded');
      expect(find.byType(CallPanel), findsOneWidget);
    });

    // The app itself can put it full screen (a call on another account, the
    // device-switch prompt): the way back out is then shown, and only that.
    testWidgets('put full screen by the app, its panel offers only the way '
        'out of full screen', (tester) async {
      final handle = tester.ensureSemantics();
      activityCall.showFullscreen();
      await pumpCallUi(tester, CallPanel(session: activityCall));
      final l10n = L10n.of(tester.element(find.byType(CallPanel)));
      expect(find.bySemanticsLabel(l10n.callExitFullscreen), findsOneWidget);
      expect(find.bySemanticsLabel(l10n.callMinimize), findsNothing);
      expect(find.bySemanticsLabel(l10n.callFullscreen), findsNothing);

      await tester.tap(find.byIcon(Icons.fullscreen_exit));
      await tester.pumpAndSettle();
      expect(activityCall.fullscreen, isFalse);
      expect(find.bySemanticsLabel(l10n.callExitFullscreen), findsNothing);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      handle.dispose();
    });
  });

  // Fullscreen puts the panel ABOVE the router: the global call tile renders
  // it from MaterialApp's builder, where nothing has an Overlay ancestor. A
  // Tooltip is an OverlayPortal, so `IconButton(tooltip:)` up there threw on
  // every rebuild and the minimize / exit-fullscreen buttons rendered as error
  // boxes (#8779). Every earlier test pumped the panel under a Scaffold, which
  // has an Overlay, and never saw it.
  testWidgets('the expanded panel renders above the router with no Overlay', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            Positioned.fill(child: CallPanel(session: session)),
          ],
        ),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      tester.takeException(),
      isNull,
      reason: 'anything that needs an Overlay takes the panel controls down',
    );
    expect(
      find.descendant(
        of: find.byType(CallPanel),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
      reason: 'a Tooltip has no Overlay to render into up here',
    );
    // Dropping the Tooltip must not drop the name a screen reader hears.
    final l10n = L10n.of(tester.element(find.byType(CallPanel)));
    expect(find.bySemanticsLabel(l10n.callMinimize), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.callFullscreen), findsOneWidget);
    handle.dispose();
  });

  // The panel covers the composer -- the chat pane's, or in fullscreen any
  // field in the app -- but covering a field does not take its focus: the
  // keyboard stayed up and the learner kept typing into a bar they could not
  // see (#8884). Every way of showing the call mounts this panel, so the panel
  // itself drops whatever had focus underneath it.
  testWidgets('the expanded panel drops focus from the field it covers', (
    tester,
  ) async {
    final composer = FocusNode();
    addTearDown(composer.dispose);
    // The composer's place in the chat: docked at the bottom of a pane the
    // panel will fill.
    await pumpCallUi(
      tester,
      Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: TextField(focusNode: composer),
          ),
        ],
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(composer.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);

    await pumpCallUi(
      tester,
      Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: TextField(focusNode: composer),
          ),
          Positioned.fill(child: CallPanel(session: session)),
        ],
      ),
    );

    expect(
      composer.hasFocus,
      isFalse,
      reason: 'the field is under the call now and cannot be typed into',
    );
    expect(
      tester.testTextInput.hasAnyClients,
      isFalse,
      reason: 'a field that kept its input connection keeps the keyboard up',
    );
  });
}
