import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/navigation/panel_registry.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/activity_detail_panel.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_session_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import 'ready_pangea_controller.dart';

/// [text] where the learner can see it, not where only its space is held.
Finder shownText(String text) => find.byElementPredicate((element) {
  final widget = element.widget;
  if (widget is! Text) return false;
  if ((widget.data ?? widget.textSpan?.toPlainText()) != text) return false;
  var shown = true;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    shown = widget is! Visibility || widget.visible;
    return shown;
  });
  return shown;
}, skipOffstage: false);

const twoSeatId = 'two-seat-activity';
const threeSeatId = 'three-seat-activity';
const discussionId = 'discussion-activity';

const ana = '@ana:fakeServer.notExisting';

/// The Matrix server as the start page meets it: everything is answered by
/// [FakeMatrixApi] except a join, which answers at once and puts the joined
/// room in the client, that room's member list, which is empty, and a read of
/// the courses' sessions, which answers [sessionPreviews]. Every request is
/// recorded, so a test can say which room was joined and whether a room was
/// created.
class RecordingMatrixApi extends http.BaseClient {
  final FakeMatrixApi _inner = FakeMatrixApi();
  Client? client;
  final List<String> requests = [];

  /// While set, answers wait for it, as on a slow connection.
  Completer<void>? hold;

  /// While set, a leave or a delete is answered only once it completes, so
  /// the leave (or the kick a delete sends) can land in sync first.
  Future<void>? exitHeldUntil;

  static const _deleteRoomPath = '/_synapse/client/pangea/v1/delete_room';

  /// The leaves and deletes the app sent, in order: `leave` or `delete`.
  List<String> get exits => [
    for (final request in requests)
      if (request.startsWith('POST ') && request.endsWith('/leave'))
        'leave'
      else if (request == 'POST $_deleteRoomPath')
        'delete',
  ];

  /// The session previews the learner's courses list, by room id. Null fails
  /// the read.
  Map<String, Object?>? sessionPreviews;

  /// While set, that read is answered only once it completes.
  Future<void>? sessionPreviewsHeldUntil;

  /// The previews read room by room, by room id: the linked session, and
  /// saved ones outside the courses. Null leaves them to [FakeMatrixApi].
  Map<String, Object?>? roomPreviews;

  /// While set, those reads are answered only once it completes.
  Future<void>? roomPreviewsHeldUntil;

  static const _sessionPreviewsPath =
      '/_synapse/client/pangea/v1/activity_session_previews';
  static const _roomPreviewPath =
      '/_synapse/client/unstable/org.pangea/room_preview';

  /// How many times the courses' sessions were read.
  int get sessionPreviewReads => requests
      .where((request) => request.endsWith(_sessionPreviewsPath))
      .length;

  /// The room ids each room-by-room read named, in order.
  final List<List<String>> roomPreviewReads = [];

  /// The sessions the page offers, by room id, and the activity version they
  /// were started on.
  Map<String, RoomSummaryResponse> openSessions = {};
  String sessionVersion = 'v1';

  static const _joinPrefix = '/_matrix/client/v3/join/';

  /// The rooms the server refuses a join to, as it does for a session nobody
  /// in it may let a new member into.
  final Set<String> refusedJoins = {};

  /// The rooms a join to fails for a reason that is not about the room.
  final Set<String> failedJoins = {};

  /// Whether creating a room fails, as a launch does when the server is down.
  bool failCreateRoom = false;

  /// The rooms a join request named, in order.
  List<String> get joinedRoomIds => [
    for (final request in requests)
      if (request.startsWith('POST $_joinPrefix'))
        request.substring('POST $_joinPrefix'.length),
  ];

  /// The body of the last createRoom request, or null when none was made.
  Map<String, dynamic>? createRoomBody() {
    final calls = FakeMatrixApi.calledEndpoints['/client/v3/createRoom'];
    if (calls == null || calls.isEmpty) return null;
    final recorded = calls.last;
    return Map<String, dynamic>.from(
      recorded is String ? jsonDecode(recorded) as Map : recorded as Map,
    );
  }

  /// The text of every message the app sent, in order.
  final List<String> sentTexts = [];

  static http.StreamedResponse _json(Map<String, Object?> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        200,
        headers: {'content-type': 'application/json'},
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = Uri.decodeComponent(request.url.path);
    requests.add('${request.method} $path');
    if (path == _roomPreviewPath) {
      roomPreviewReads.add(request.url.queryParameters['rooms']!.split(','));
    }
    final hold = this.hold;
    return hold == null
        ? _answer(request, path)
        : hold.future.then((_) => _answer(request, path));
  }

  Future<http.StreamedResponse> _answer(http.BaseRequest request, String path) {
    if (request.method == 'PUT' && path.contains('/typing/')) {
      return Future.value(_json({}));
    }
    if (path.contains('/send/')) {
      // ignore: avoid_print
      print('SENDREQ ${request.runtimeType} $path');
    }
    if (request.method == 'PUT' &&
        path.contains('/send/m.room.message/') &&
        request is http.Request) {
      sentTexts.add(
        (jsonDecode(request.body) as Map<String, dynamic>)['body'] as String,
      );
      return Future.value(_json({'event_id': '\$sent${sentTexts.length}'}));
    }
    if (failCreateRoom &&
        request.method == 'POST' &&
        path.endsWith('/createRoom')) {
      return Future.value(
        http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({'errcode': 'M_UNKNOWN', 'error': 'Server is down'}),
            ),
          ),
          500,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    if (request.method == 'POST' && path.startsWith(_joinPrefix)) {
      final roomId = path.substring(_joinPrefix.length);
      if (refusedJoins.contains(roomId) || failedJoins.contains(roomId)) {
        final refused = refusedJoins.contains(roomId);
        return Future.value(
          http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'errcode': refused ? 'M_UNKNOWN' : 'M_LIMIT_EXCEEDED',
                  'error': refused ? 'No known servers' : 'Too many requests',
                }),
              ),
            ),
            refused ? 404 : 429,
            headers: {'content-type': 'application/json'},
          ),
        );
      }
      final client = this.client!;
      final room = Room(
        id: roomId,
        client: client,
        membership: Membership.join,
      );
      if (openSessions[roomId] case final session?) {
        // The joined room carries its plan reference, as a sync brings it.
        room.setState(
          activitySessionStateEvent(
            room,
            type: PangeaEventTypes.activityPlan,
            content: {
              'activity_id': session.activityId,
              'version_id': sessionVersion,
              'play_level': session.playLevel.value,
            },
          ),
        );
      }
      client.rooms.add(room);
      return Future.value(
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'room_id': roomId}))),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    if (request.method == 'POST' &&
        (path.endsWith('/leave') || path == _deleteRoomPath)) {
      return (exitHeldUntil ?? Future<void>.value()).then((_) => _json({}));
    }
    if (joinedRoomIds.any(
      (id) => path == '/_matrix/client/v3/rooms/$id/members',
    )) {
      return Future.value(_json({'chunk': []}));
    }
    if (path == _sessionPreviewsPath && sessionPreviews != null) {
      return (sessionPreviewsHeldUntil ?? Future<void>.value()).then(
        (_) => _json({'rooms': sessionPreviews}),
      );
    }
    if (path == _roomPreviewPath && roomPreviews != null) {
      return (roomPreviewsHeldUntil ?? Future<void>.value()).then(
        (_) => _json({'rooms': roomPreviews}),
      );
    }
    return _inner.send(request);
  }
}

/// The activity start page, standalone (no course), with its plans in the plan
/// cache and its open sessions seeded into the discovery cache the page reads
/// them from.
class StartPageHarness {
  late RecordingMatrixApi api;
  late Client client;
  late SharedPreferences store;
  GoRouter? router;

  static Map<String, dynamic> planJson(
    String activityId,
    String mode,
    List<String> roles,
  ) => {
    'activity_id': activityId,
    'title': 'Order at a cafe',
    'mode': mode,
    'l2': 'es',
    'cefr_level': 'A1',
    'user_id': '@teacher:fakeServer.notExisting',
    'roles': [
      for (final role in roles) {'role_id': role, 'name': role},
    ],
  };

  /// Once per test file: the temp storage, dotenv, and the three plans read
  /// into the plan cache (there is no server, so a mock client serves them).
  Future<void> setUpAll() async {
    final tempDir = Directory.systemTemp.createTempSync('start_flow');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // The chat holds the screen awake while a voice message plays.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (message) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    // A finished check plays a sound; nothing here plays one.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in const [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async {
        return null;
      });
    }
    dotenv.testLoad(
      mergeWith: {
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
        'CHOREO_API': 'https://choreo.test',
        'BOT_NAME': '@bot:fakeServer.notExisting',
      },
    );
    await GetStorage.init('env_override');
    await GetStorage.init('activity_plan_storage');
    // Opened by the first join; opened inside one test, it would never answer
    // in the next.
    await GetStorage.init('activity_session_preview_storage');
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    await AppSettings.init(loadWebConfigFile: false);

    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    final plans = {
      twoSeatId: planJson(twoSeatId, 'Roleplay', ['Waiter', 'Customer']),
      threeSeatId: planJson(threeSeatId, 'Roleplay', ['A', 'B', 'C']),
      discussionId: planJson(discussionId, 'Discussion', ['participant']),
    };
    await http.runWithClient(
      () async {
        for (final id in plans.keys) {
          final lookup = await ActivityPlanRepo.instance.lookup(id);
          expect(lookup.status, ActivityPlanLookupStatus.found);
        }
      },
      () => MockClient(
        (request) async => http.Response(
          jsonEncode({
            'plan': plans[request.url.pathSegments.last],
            'l1': 'en',
            'version_id': 'v1',
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  }

  Future<void> setUp() async {
    api = RecordingMatrixApi();
    client = await getTestClient(
      httpClient: api,
      importantStateEvents: {'pangea.activity_plan'},
    );
    api.client = client;
    MatrixState.pangeaController = FakePangeaController(client: client);
    FakeMatrixApi.calledEndpoints.clear();
    DiscoveredSessionsCache.instance.clear();
    PlayLevelIntent.clear();
  }

  Future<void> tearDown() async {
    DiscoveredSessionsCache.instance.clear();
    PlayLevelIntent.clear();
    await client.dispose();
  }

  /// An open session of [activityId] played at [level]: one learner seated,
  /// one seat free. [closed] is one the server says no new member can join.
  static RoomSummaryResponse openSession(
    String activityId,
    PlayLevel level, {
    bool closed = false,
  }) => RoomSummaryResponse.fromJson({
    ...openSessionJson(activityId, level),
    if (closed) 'closed_to_new_members': true,
  }, l1Code: 'en');

  /// [openSession] as the server sends it.
  static Map<String, dynamic> openSessionJson(
    String activityId,
    PlayLevel level,
  ) => {
    'pangea.activity_plan': {
      'default': {
        'content': {'activity_id': activityId, 'play_level': level.value},
      },
    },
    'pangea.activity_roles': {
      'default': {
        'content': {
          'roles': {
            'Waiter': {'id': 'Waiter', 'user_id': ana, 'role': 'Waiter'},
          },
        },
      },
    },
    'membership_summary': {ana: 'join'},
  };

  /// Puts the open sessions the page will offer into the discovery cache.
  void seedOpenSessions(
    String activityId,
    Map<String, RoomSummaryResponse> sessions,
  ) {
    api.openSessions = sessions;
    DiscoveredSessionsCache.instance.updateActivity(activityId, sessions);
  }

  /// Opens [activityId]'s start page and waits for its plan. A launch token in
  /// the address (what Play with Pangea Bot and Start my own add) opens the
  /// role picker, as in the app.
  /// [parentId] opens it in that course, as the course plan does. [wide] opens
  /// it in the wide layout's left panel. [launch] opens it on the role picker,
  /// as a launch link does. [wrap] puts the narrow page inside a widget of the
  /// test's own. [roomId] opens it on that session, as a ping, a push or a
  /// link does. [onFirstFrame] runs after the page's first frame, and
  /// [whileOpening] once what can arrive without the plan's read has.
  Future<void> openStartPage(
    WidgetTester tester,
    String activityId, {
    String? parentId,
    String? roomId,
    bool wide = false,
    bool launch = false,
    Widget Function(Widget page)? wrap,
    void Function()? onFirstFrame,
    Future<void> Function()? whileOpening,
  }) async {
    if (wide) {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    router = GoRouter(
      initialLocation: WorkspaceNav.openActivity(
        Uri.parse('/'),
        activityId,
        launch: launch,
      ),
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => wide
              ? _WideLeftPanel(state.uri)
              : (wrap ?? (page) => page)(
                  ActivitySessionStartPage(
                    activityId: activityId,
                    parentId: parentId,
                    roomId: roomId ?? activityFor(state)?.roomId,
                    launch: activityFor(state)?.launch ?? false,
                  ),
                ),
        ),
      ],
    );
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    // The app's own text loads before it draws a page.
    final pageFinder = find.byType(
      ActivitySessionStartPage,
      skipOffstage: false,
    );
    for (var i = 0; i < 20 && pageFinder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    onFirstFrame?.call();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await whileOpening?.call();
    // The plan comes out of the plan cache through file reads, which finish
    // only on the real clock, never on the test's fake one.
    final page = tester.state<ActivitySessionStartState>(
      find.byType(ActivitySessionStartPage),
    );
    for (var i = 0; i < 100 && page.loading; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(page.activity?.activityId, activityId);
    await settle(tester);
  }

  /// The chat page of [room], as a route of its own, opened at [location].
  /// [textScale] below 1 fits menus whose longer rows the test font, which
  /// draws every glyph a full em wide, pushes past their fixed width.
  /// [theme] is Material's default unless given.
  Future<void> mountChat(
    WidgetTester tester,
    Room room, {
    String location = '/',
    double textScale = 1,
    ThemeData? theme,
  }) {
    MatrixState.pangeaController = ReadyPangeaController(client);
    router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => ChatPageWithRoom(room: room),
        ),
      ],
    );
    return tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          theme: theme,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
  }

  /// A started session of the two-seat activity, as the chat shows it, played
  /// at [level] (no `play_level` key at all when null), with the learner and
  /// [partner] (a classmate unless given) seated, and the chat mounted on it
  /// at [location]. Waits for the timeline.
  Future<Room> mountSession(
    WidgetTester tester,
    PlayLevel? level, {
    String partner = ana,
    String location = '/',
    double textScale = 1,
    ThemeData? theme,
  }) async {
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(id: 'r1', userId: client.userID!, role: 'Fan'),
        'r2': ActivityRoleModel(id: 'r2', userId: partner, role: 'Visitor'),
      },
    );
    final plan = Map<String, dynamic>.from(
      room.getState(PangeaEventTypes.activityPlan)!.content,
    );
    if (level != null) plan['play_level'] = level.value;
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityPlan,
        content: plan,
      ),
    );
    for (final id in [client.userID!, partner]) {
      room.setState(
        activitySessionStateEvent(
          room,
          type: EventTypes.RoomMember,
          stateKey: id,
          senderId: id,
          content: {'membership': 'join'},
        ),
      );
    }
    room.setState(
      activitySessionStateEvent(
        room,
        type: EventTypes.RoomPowerLevels,
        content: {
          'users': {client.userID!: 100},
          'events': {
            PangeaEventTypes.activityRole: 0,
            PangeaEventTypes.activitySummary: 0,
          },
        },
      ),
    );
    client.rooms.add(room);
    await mountChat(
      tester,
      room,
      location: location,
      textScale: textScale,
      theme: theme,
    );
    // The timeline loads on the real clock.
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    return room;
  }

  /// Frames for a second, enough for dialogs and route changes to land. The
  /// page never settles (its spinners run), so `pumpAndSettle` is not used.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  L10n l10n(WidgetTester tester) => L10n.of(
    tester.element(find.byType(ActivitySessionStartPage, skipOffstage: false)),
  );

  Uri get location => router!.routeInformationProvider.value.uri;

  /// Whether the address asks for the role picker (a launch).
  bool get launching => activityInfoFor(location)?.launch ?? false;
}

/// The open activity in the slot `WorkspaceShell` gives a left panel.
class _WideLeftPanel extends StatelessWidget {
  final Uri uri;

  const _WideLeftPanel(this.uri);

  @override
  Widget build(BuildContext context) {
    final token = parseOpenPanels(uri).left.single;
    return Stack(
      children: [
        LeftPanelSlot(
          token: token,
          top: 0,
          bottom: 0,
          left: 0,
          width: PanelWidths.wideIdeal,
          child: LeftPanelActivityDetailsSubpage(
            param: (token as ActivityPanelToken).param!,
          ),
        ),
      ],
    );
  }
}

/// Skips `initMatrix()`: the page reads the client and the analytics service
/// back out of the tree, nothing else.
class _TestMatrixState extends MatrixState {
  final AnalyticsDataService _service = _FakeAnalyticsDataService();

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  AnalyticsDataService get analyticsDataService => _service;
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _FakeAnalyticsDataService implements AnalyticsDataService {
  @override
  final Completer<void> initCompleter = Completer<void>()..complete();

  @override
  DerivedAnalyticsDataModel? cachedDerivedDataFor(String language) => null;

  @override
  Future<DerivedAnalyticsDataModel> derivedData(String language) async =>
      DerivedAnalyticsDataModel();

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
