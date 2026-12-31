import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/features/bot_call/bot_call_captions.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_call_panel.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/calls/global_call_tile.dart';
import '../get_test_client.dart';

import 'package:pangea_call_capture/pangea_call_capture.dart'
    show CallForegroundControl;

class _Foreground extends CallForegroundControl {
  final List<String> trace = [];
  void Function(String action)? handler;

  @override
  Future<int> start({
    required String peer,
    required bool video,
    required String muteLabel,
    required String channelName,
  }) async {
    trace.add('start($muteLabel)');
    return 7;
  }

  @override
  Future<void> stop({required int generation}) async =>
      trace.add('stop($generation)');

  @override
  int onAction(void Function(String action) handle) {
    handler = handle;
    return 1;
  }

  @override
  void clearActionHandler(int epoch) => handler = null;
}

class _Engine extends LiveVoiceEngine {
  bool hungUp = false;
  final _events = StreamController<VoiceEvent>.broadcast(sync: true);
  final _connection = StreamController<VoiceConnection>.broadcast(sync: true);
  void connect() => _connection.add(VoiceConnection.connected);
  void emit(String type, [Map<String, dynamic> data = const {}]) =>
      _events.add(VoiceEvent(type, {'type': type, ...data}));

  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {}
  @override
  void send(Map<String, dynamic> event) {}
  @override
  void setMuted(bool muted) {}
  @override
  Future<void> hangUp() async => hungUp = true;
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

/// A live call with Pangea Bot in the app's call shell: the friend call's own
/// floating tile while its session screen is not showing it, hanging up
/// through the session, and one call at a time.
/// A few frames, for a screen that never settles: the tile's bot face is a
/// network image that spins while it loads.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late Client client;
  late ActivityCallFinisher finisher;

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // The tile's bot face caches its still image in a database, which the
    // test VM has only through the FFI factory.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('bot_call_shell');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:x'});
    client = await getTestClient();
    client.rooms.add(
      Room(id: '!session:x', client: client, membership: Membership.join),
    );
    finisher = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => false,
    );
  });
  tearDown(() => BotCallSession.active.value = null);

  testWidgets('the floating tile shows a live bot call while its screen is '
      'not in front, and its hang up ends the call through the session', (
    tester,
  ) async {
    final engine = _Engine();
    // Its own finisher: the ending's pass runs in this test's fake time, and
    // a pass left unfinished there must not hold up the shared one.
    final own = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => false,
    );
    final session = BotCallSession.forTest('!session:x', own, engine);
    BotCallSession.active.value = session;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(
          body: BotCallFloatingTile(child: SizedBox.expand()),
        ),
      ),
    );
    await _frames(tester);
    expect(find.byType(CallMiniTile), findsOneWidget);
    // Named and drawn as Pangea Bot is everywhere else, whatever the bot
    // account's own profile says.
    expect(find.text('Pangea Bot'), findsOneWidget);
    expect(find.byType(BotFace), findsOneWidget);

    // Its session screen shows it: the tile stands down.
    session.attachPresenter();
    await _frames(tester);
    expect(find.byType(CallMiniTile), findsNothing);
    session.detachPresenter();
    await _frames(tester);
    expect(find.byType(CallMiniTile), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(session.controller.ended, isTrue);
    expect(engine.hungUp, isTrue);
    // Lets the ending's own bounded waits run out.
    await tester.pump(const Duration(seconds: 10));
  });

  /// The bot call's screen for [session], in [theme] or the app's default.
  Future<void> pumpPanel(
    WidgetTester tester, {
    ThemeData? theme,
    ThemeData? darkTheme,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: theme,
        darkTheme: darkTheme,
        themeMode: ThemeMode.light,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(kToolbarHeight),
            child: CallHeaderTheme(
              roomId: '!session:x',
              calls: ValueNotifier(null),
              docksUnderGoals: true,
              child: AppBar(title: const Text('Goals')),
            ),
          ),
          body: const Stack(
            children: [
              BotCallHost(roomId: '!session:x', docksUnderGoals: true),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);
  }

  BotCallSession newSession(_Engine engine) {
    final own = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => false,
    );
    return BotCallSession.active.value = BotCallSession.forTest(
      '!session:x',
      own,
      engine,
    );
  }

  Future<void> end(WidgetTester tester, BotCallSession session) async {
    unawaited(session.hangUp());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    // Lets the ending's own bounded waits run out.
    await tester.pump(const Duration(seconds: 10));
  }

  // The row's order is the owner's.
  const rowOrder = ['Hang up', 'Mute', 'Hide captions', 'Hint', 'Repeat'];

  CallControl control(WidgetTester tester, String name) =>
      tester.widget<CallControl>(
        find.byWidgetPredicate((w) => w is CallControl && w.label == name),
      );

  testWidgets('the call has one row of five equal controls, named but not '
      'captioned, at every phone width', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final handle = tester.ensureSemantics();
    final session = newSession(_Engine());

    for (final (width, size) in [(320.0, 48.0), (360.0, 56.0), (820.0, 56.0)]) {
      tester.view.physicalSize = Size(width, 700);
      await pumpPanel(tester);
      expect(tester.takeException(), isNull, reason: 'fits at $width');
      expect(find.byType(CallControl), findsNWidgets(5));
      final rects = [
        for (final name in rowOrder) tester.getRect(find.byTooltip(name)),
      ];
      for (final rect in rects) {
        expect(rect.size, Size.square(size), reason: 'at $width');
        expect(rect.top, rects.first.top);
      }
      final xs = [for (final rect in rects) rect.left];
      expect(xs, orderedEquals([...xs]..sort()));
      expect(xs.first, greaterThanOrEqualTo(0));
      expect(rects.last.right, lessThanOrEqualTo(width));
      for (final name in rowOrder) {
        expect(find.text(name), findsNothing);
        expect(find.bySemanticsLabel(name), findsOneWidget);
      }
    }
    // The bot is its face here, with no name under it.
    expect(find.text('Pangea Bot'), findsNothing);
    handle.dispose();
    await end(tester, session);
  });

  testWidgets('the controls follow the call, and Minimize in the corner takes '
      'them away', (tester) async {
    final engine = _Engine();
    final session = newSession(engine);
    await pumpPanel(tester);
    // Hint is off while the opener is asked for and on once it has started.
    await session.controller.start();
    engine.connect();
    engine.emit('session.created');
    await _frames(tester);
    expect(control(tester, 'Hint').onPressed, isNull);
    engine.emit('response.created', {
      'response': {'id': 'r0'},
    });
    // One frame, no time: not the call's once-a-second tick, the change
    // itself must rebuild the button.
    await tester.pump();
    expect(control(tester, 'Hint').onPressed, isNotNull);

    await tester.tap(find.byTooltip('Minimize call'));
    await _frames(tester);
    expect(session.minimized, isTrue);
    expect(find.byType(CallControl), findsNothing);
    await end(tester, session);
  });

  testWidgets("the clock is in the panel's top corner opposite Minimize, while "
      'words about the call stay with the bot', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    final engine = _Engine();
    final session = newSession(engine);
    session.controller.caption.value = const BotCaption(0, 'Hola');
    await pumpPanel(tester);
    final panel = tester.getRect(find.byType(BotCallHost));
    // Not up yet: words, over the captions, and no clock.
    final connecting = tester.getRect(find.text('Connecting'));
    expect(connecting.center.dx, closeTo(panel.center.dx, 1));

    await session.controller.start();
    engine.connect();
    engine.emit('session.created');
    engine.emit('response.created', {
      'response': {'id': 'r0'},
    });
    await _frames(tester);
    expect(find.text('Connecting'), findsNothing);
    final clock = tester.getRect(find.textContaining(RegExp(r'^0:0\d$')));
    expect(clock.left, panel.left + 16);
    expect(clock.top, panel.top + 12);
    final minimize = tester.getRect(find.byTooltip('Minimize call'));
    expect(minimize.right, closeTo(panel.right, 5));
    expect(minimize.center.dy, closeTo(clock.center.dy, 1));

    // Too short for a face, the captions keep clear of both corners.
    tester.view.physicalSize = const Size(667, 320);
    await _frames(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byType(BotCallCaptions)).top,
      greaterThanOrEqualTo(
        tester.getRect(find.textContaining(RegExp(r'^0:0\d$'))).bottom,
      ),
    );
    await end(tester, session);
  });

  testWidgets('the captions control is lit while captions show', (
    tester,
  ) async {
    final dark = ThemeData.dark();
    final session = newSession(_Engine());
    await pumpPanel(tester, theme: ThemeData.light(), darkTheme: dark);
    expect(
      control(tester, 'Hide captions').background,
      dark.colorScheme.primary,
    );
    await tester.tap(find.byTooltip('Hide captions'));
    await _frames(tester);
    final off = control(tester, 'Captions');
    expect(off.background, control(tester, 'Mute').background);
    expect(off.foreground, Colors.white);
    await end(tester, session);
  });

  testWidgets('the hint control is lit while its hint shows, apart from the '
      'captions, and pressing it again puts the hint away', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    final dark = ThemeData.dark();
    final session = newSession(_Engine());
    session.controller.caption.value = const BotCaption(0, 'Hola');
    await pumpPanel(tester, theme: ThemeData.light(), darkTheme: dark);
    expect(control(tester, 'Hint').toggled, isFalse);

    session.controller.hint.value = 'Quiero un café';
    await _frames(tester);
    final lit = control(tester, 'Hint');
    expect(lit.toggled, isTrue);
    expect(lit.background, dark.colorScheme.primary);
    expect(lit.foreground, dark.colorScheme.onPrimary);
    // Under a bulb of the same colour, with no heading.
    final hint = tester.getRect(find.text('Quiero un café'));
    final bulb = find.byWidgetPredicate(
      (w) => w is Icon && w.icon == Icons.lightbulb && w.semanticLabel != null,
    );
    expect(tester.widget<Icon>(bulb).color, dark.colorScheme.primary);
    expect(tester.getRect(bulb).bottom, lessThan(hint.top));
    expect(
      tester.getRect(bulb).top,
      greaterThan(tester.getRect(find.byType(BotCallCaptions)).bottom),
    );
    for (final words in ['Hola', 'Quiero un café']) {
      expect(tester.widget<Text>(find.text(words)).style?.fontSize, 20);
    }

    await tester.tap(find.byTooltip('Hint'));
    await _frames(tester);
    expect(find.text('Quiero un café'), findsNothing);
    expect(control(tester, 'Hint').toggled, isFalse);
    await end(tester, session);
  });

  testWidgets("the header over the call is in the app's dark theme only while "
      'its panel shows', (tester) async {
    final session = newSession(_Engine());
    await pumpPanel(
      tester,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
    );
    Brightness header() =>
        Theme.of(tester.element(find.text('Goals'))).brightness;
    expect(header(), Brightness.dark);
    session.minimize();
    await tester.pumpAndSettle();
    expect(header(), Brightness.light);
    session.expand();
    await _frames(tester);
    expect(header(), Brightness.dark);
    BotCallSession.active.value = null;
    await tester.pumpAndSettle();
    expect(header(), Brightness.light);
  });

  // A short laptop window cut the call's screen off and a long reply lost
  // its first lines (#10024).
  testWidgets('the call fits a short screen, holds more caption lines where '
      'there is room, and a hint takes their place where both do not fit', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final own = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => false,
    );
    final session = BotCallSession.forTest('!session:x', own, _Engine());
    BotCallSession.active.value = session;
    session.controller.caption.value = BotCaption(
      0,
      List.filled(80, 'palabra').join(' '),
    );
    final captions = find.byType(BotCallCaptions);

    Future<void> showAt(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(
            body: Stack(
              children: [
                BotCallHost(roomId: '!session:x', docksUnderGoals: true),
              ],
            ),
          ),
        ),
      );
      await _frames(tester);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
    }

    // A whole number of lines, as a height: rounded off the division.
    int captionLines() =>
        (tester.getSize(captions).height /
                BotCallCaptions.lineHeightOf(tester.element(captions)))
            .round();

    // The pane left under a session's header in a 480px and a 600px window.
    await showAt(const Size(900, 380));
    expect(captionLines(), 3);
    await showAt(const Size(900, 500));
    expect(captionLines(), 3);
    await showAt(const Size(900, 900));
    expect(captionLines(), 6);

    final hint = List.filled(30, 'pista').join(' ');
    session.controller.hint.value = hint;
    await showAt(const Size(900, 900));
    expect(captions, findsOneWidget);
    expect(find.text(hint), findsOneWidget);
    await showAt(const Size(900, 380));
    expect(captions, findsOneWidget);
    expect(find.text(hint), findsOneWidget);
    // Shorter still, the hint takes the captions' place.
    await showAt(const Size(900, 300));
    expect(captions, findsNothing);
    expect(find.text(hint), findsOneWidget);
    // A hint longer than its room scrolls, with its bar showing.
    final hintBar = find.ancestor(
      of: find.text(hint),
      matching: find.byType(Scrollbar),
    );
    expect(hintBar, findsOneWidget);
    expect(tester.widget<Scrollbar>(hintBar).thumbVisibility, isTrue);

    unawaited(session.hangUp());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('minimized, a bot call docks directly under the goals header '
      'and its tile brings the panel back', (tester) async {
    final engine = _Engine();
    final own = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () async => false,
    );
    final session = BotCallSession.forTest('!session:x', own, engine);
    BotCallSession.active.value = session;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          appBar: AppBar(title: const Text('Session')),
          body: Stack(
            children: [
              const Positioned.fill(child: Text('the session')),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: DockedCallTile(
                  roomId: '!session:x',
                  calls: ValueNotifier<call_ui.CallSession?>(null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);
    expect(find.byType(CallMiniTile), findsNothing);

    // The panel's Minimize (its mascot cannot render in a test).
    session.minimize();
    await _frames(tester);
    expect(session.minimized, isTrue);
    final tile = find.byType(CallMiniTile);
    expect(tile, findsOneWidget);
    expect(find.text('the session'), findsOneWidget);
    final margin = GoalHeaderConstants.dockedCallMargin(
      tester.element(find.byType(DockedCallTile)),
    );
    // At the top of the chat, under the app bar that holds the goal header.
    expect(
      tester.getRect(tile).top,
      closeTo(tester.getRect(find.byType(AppBar)).bottom + margin, 0.5),
    );

    await tester.tap(find.text('Pangea Bot'));
    await _frames(tester);
    expect(session.minimized, isFalse);
    expect(find.byType(CallMiniTile), findsNothing);
    BotCallSession.active.value = null;
    await _frames(tester);
  });

  test('ending the activity during a live bot call hangs it up as Hang up '
      'does and stores no done intent; one still connecting is hung up '
      'and the done intent stored', () async {
    final store = InMemoryActivityCallStore();
    final own = ActivityCallFinisher(
      client: client,
      store: store,
      ready: () async => false,
    )..start();
    addTearDown(own.dispose);
    final session = client.getRoomById('!session:x')!;

    final engine = _Engine();
    final live = BotCallSession.forTest('!session:x', own, engine);
    BotCallSession.active.value = live;
    await live.controller.start();
    engine.connect();
    await pumpEventQueue();
    expect(live.connectedAt, isNotNull);

    await ActivityCallFinisher.requestDone(session);
    await pumpEventQueue();
    expect(live.controller.ended, isTrue);
    expect(engine.hungUp, isTrue);
    expect(await store.intents(), isEmpty);

    final connecting = _Engine();
    final early = BotCallSession.forTest('!session:x', own, connecting);
    BotCallSession.active.value = early;
    await early.controller.start();
    expect(early.connectedAt, isNull);

    await ActivityCallFinisher.requestDone(session);
    await pumpEventQueue();
    expect(early.controller.ended, isTrue);
    expect(connecting.hungUp, isTrue);
    final intents = await store.intents();
    expect(intents.map((i) => i.reason), ['done']);
  });

  test('a live bot call covers its own session screen only, so nothing from '
      'its timeline opens over it', () {
    expect(BotCallSession.presentedIn('!session:x'), isNull);
    final live = BotCallSession.forTest('!session:x', finisher, _Engine());
    BotCallSession.active.value = live;
    expect(BotCallSession.presentedIn('!session:x'), same(live));
    expect(BotCallSession.presentedIn('!other:x'), isNull);
  });

  test('a bot call covers its session unless minimized on a screen that '
      'docks it; where it cannot dock it is its panel', () {
    final live = BotCallSession.forTest('!session:x', finisher, _Engine());
    BotCallSession.active.value = live;
    bool covers(String room, {bool docks = true}) =>
        botCallPanelCovers(room, docksUnderGoals: docks);
    expect(covers('!session:x'), isTrue);
    expect(covers('!other:x'), isFalse);

    live.minimize();
    expect(covers('!session:x'), isFalse, reason: 'docked: chat in view');
    expect(covers('!session:x', docks: false), isTrue, reason: 'its panel');
    live.expand();
    expect(covers('!session:x'), isTrue);
  });

  // The docked tile reads the same bot session the host does: it shows on
  // the very frame the call is minimized and goes on the frame it is
  // expanded. (The host's panel side is not pumped: its mascot cannot
  // render in a widget test.)
  testWidgets('the docked tile shows on the frame a bot call is minimized and '
      'goes on the frame it is expanded', (tester) async {
    final live = BotCallSession.forTest('!session:x', finisher, _Engine());
    BotCallSession.active.value = live;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: DockedCallTile(
            roomId: '!session:x',
            calls: ValueNotifier<call_ui.CallSession?>(null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CallMiniTile), findsNothing);

    live.minimize();
    await tester.pump();
    expect(find.byType(CallMiniTile), findsOneWidget);

    live.expand();
    await tester.pump();
    expect(find.byType(CallMiniTile), findsNothing);
    BotCallSession.active.value = null;
  });

  test('no other call starts while a bot call is live', () {
    BotCallSession.refuseWhileLive();
    BotCallSession.active.value = BotCallSession.forTest(
      '!session:x',
      finisher,
      _Engine(),
    );
    expect(BotCallSession.refuseWhileLive, throwsA(isA<AlreadyInACall>()));
  });

  // A bot call's minutes are the session's, as its turns are, so the
  // session's speaking time counts the call.
  test('a bot call that connected reports its time under the session; one '
      'that never connected reports none', () async {
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:x',
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'DOSAGE_VOICE_MESSAGES_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    );
    addTearDown(() => dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:x'}));
    // Sent at once, at the call's end: every posted body is kept.
    final posted = <Map<String, dynamic>>[];
    final buffer = DosageAudioBuffer(
      httpClient: MockClient((req) async {
        posted.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'coverage': 0}), 202);
      }),
    );
    DosageAudioBuffer.debugPutAccount(client.userID!, buffer);
    addTearDown(DosageAudioBuffer.debugResetAccounts);

    final engine = _Engine();
    final talked = BotCallSession.forTest('!session:x', finisher, engine);
    await talked.controller.start();
    engine.connect();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await talked.hangUp();
    await pumpEventQueue();
    final calls = [
      for (final body in posted) ...(body['calls'] as List? ?? const []),
    ];
    expect(calls, hasLength(1));
    expect(calls.single['room_id'], '!session:x');
    expect(calls.single['connected_ms'], greaterThan(0));

    final early = BotCallSession.forTest('!session:x', finisher, _Engine());
    await early.controller.start();
    await early.hangUp();
    await pumpEventQueue();
    expect([
      for (final body in posted) ...(body['calls'] as List? ?? const []),
    ], hasLength(1));
    expect(buffer.bufferedCalls, isEmpty);
  });

  // A Hard activity call is listening as well as speaking: what the learner
  // heard of the bot is credited once, at the end, as call listening under
  // the session.
  test('a bot call credits the bot\'s spoken time once as call listening; '
      'one where the bot never spoke credits none', () async {
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:x',
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'DOSAGE_VOICE_MESSAGES_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    );
    addTearDown(() => dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:x'}));
    final posted = <Map<String, dynamic>>[];
    final buffer = DosageAudioBuffer(
      httpClient: MockClient((req) async {
        posted.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'coverage': 0}), 202);
      }),
    );
    DosageAudioBuffer.debugPutAccount(client.userID!, buffer);
    addTearDown(DosageAudioBuffer.debugResetAccounts);
    List<Map<String, dynamic>> listened() => [
      for (final body in posted)
        for (final event in (body['events'] as List? ?? const []))
          if (event['category'] == 'call_recording')
            event as Map<String, dynamic>,
      for (final event in buffer.bufferedEvents)
        if (event.category == DosageListeningCategory.callRecording)
          event.toJson(),
    ];

    final engine = _Engine();
    final talked = BotCallSession.forTest('!session:x', finisher, engine);
    await talked.controller.start();
    engine.connect();
    await pumpEventQueue();
    engine.emit('session.created');
    engine.emit('response.created', {
      'response': {'id': 'r0'},
    });
    engine.emit('output_audio_buffer.started', {'response_id': 'r0'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    engine.emit('response.done', {
      'response': {'id': 'r0', 'status': 'completed'},
    });
    engine.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
    await talked.hangUp();
    await pumpEventQueue();
    final spoken = talked.controller.botSpokenTime.inMilliseconds;
    expect(spoken, greaterThan(0));
    expect(listened(), hasLength(1));
    expect(listened().single['room_id'], '!session:x');
    expect(listened().single['elapsed_ms'], spoken);

    final silent = BotCallSession.forTest('!session:x', finisher, _Engine());
    await silent.controller.start();
    await silent.hangUp();
    await pumpEventQueue();
    expect(listened(), hasLength(1));
  });

  test('the ongoing-call service starts when the call is up and stops with '
      'it; its Hang up ends the call', () async {
    final engine = _Engine();
    final foreground = _Foreground();
    final session = BotCallSession.forTest(
      '!session:x',
      finisher,
      engine,
      foreground: foreground,
    );
    await session.controller.start();
    engine.connect();
    await pumpEventQueue();
    expect(foreground.trace, ['start()']);
    expect(foreground.handler, isNotNull);

    foreground.handler!('hangup');
    await pumpEventQueue();
    expect(session.controller.ended, isTrue);
    expect(foreground.trace, ['start()', 'stop(7)']);
    expect(foreground.handler, isNull);
  });

  test('a bot call ending in the background keeps the ongoing-call service '
      'until the finisher has gone over it, then lets it go', () async {
    // The finisher's pass waits here, as on a slow upload or send.
    final pass = Completer<bool>();
    final saving = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () => pass.future,
    );
    addTearDown(saving.dispose);
    final engine = _Engine();
    final foreground = _Foreground();
    final session = BotCallSession.forTest(
      '!session:x',
      saving,
      engine,
      foreground: foreground,
    );
    await session.controller.start();
    engine.connect();
    await pumpEventQueue();
    expect(foreground.trace, ['start()']);

    // Hang up from the notification, the app in the background.
    foreground.handler!('hangup');
    await pumpEventQueue();
    expect(session.controller.ended, isTrue);
    expect(foreground.trace, ['start()']);

    pass.complete(true);
    await pumpEventQueue();
    expect(foreground.trace, ['start()', 'stop(7)']);
  });

  test('a save that never ends keeps the ongoing-call service only until '
      'the bound, then lets it go', () async {
    // A pass that never completes.
    final stuck = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      ready: () => Completer<bool>().future,
    );
    addTearDown(stuck.dispose);
    final engine = _Engine();
    final foreground = _Foreground();
    final session = BotCallSession.forTest(
      '!session:x',
      stuck,
      engine,
      foreground: foreground,
      serviceBound: const Duration(milliseconds: 300),
    );
    await session.controller.start();
    engine.connect();
    await pumpEventQueue();
    expect(foreground.trace, ['start()']);

    foreground.handler!('hangup');
    await pumpEventQueue();
    expect(session.isOver, isTrue);
    expect(foreground.trace, ['start()']);

    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(foreground.trace, ['start()', 'stop(7)']);
  });

  test(
    'the account going away ends a live bot call as a drop and stops '
    'its service, found by its own finisher (no call service needed)',
    () async {
      final engine = _Engine();
      final foreground = _Foreground();
      final session = BotCallSession.forTest(
        '!session:x',
        finisher,
        engine,
        foreground: foreground,
      );
      BotCallSession.active.value = session;
      await session.controller.start();
      engine.connect();
      await pumpEventQueue();
      expect(foreground.trace, ['start()']);

      // Another account going away leaves it alone.
      await BotCallSession.endForTeardown(
        finisher: ActivityCallFinisher(
          client: client,
          store: InMemoryActivityCallStore(),
          ready: () async => false,
        ),
      );
      expect(BotCallSession.active.value, same(session));
      // Its own account going away (by its call finisher, which every account
      // has, with or without a friend call's call service) ends it.
      await BotCallSession.endForTeardown(finisher: finisher);
      await pumpEventQueue();
      expect(BotCallSession.active.value, isNull);
      expect(session.controller.ended, isTrue);
      expect(engine.hungUp, isTrue);
      expect(foreground.trace, ['start()', 'stop(7)']);
    },
  );
}
