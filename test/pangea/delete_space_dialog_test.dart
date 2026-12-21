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
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/chat/chat_details/confirm_delete_space_dialog.dart';
import 'package:fluffychat/routes/chat/chat_details/delete_space_dialog.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'settle_participants.dart';
import 'tutorials/fake_tutorial_progress.dart';

/// Deleting a course finishes even when the Delete row that started it is
/// gone. On a phone the keyboard for the course code takes most of the course
/// sheet's height, and a short sheet swaps its page for the circles-only peek,
/// so the row is unmounted while the teacher is still confirming.

/// Skips `initMatrix()`: the page only needs a client and a navigator.
class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
    super.key,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _CoursePageTestPangeaController extends FakePangeaController {
  final GlobalKey<MatrixState> matrixKey;

  _CoursePageTestPangeaController(this.matrixKey);

  @override
  MatrixState get matrixState => matrixKey.currentState!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  const spaceId = '!course:fakeServer.notExisting';
  const chatId = '!chat:fakeServer.notExisting';
  const courseName = 'Spanish 101';
  const coursePath = '/course';
  const openHeight = 700.0;
  // What the keyboard leaves of the sheet (MobileNavWidget's keyboard floor).
  const heightUnderKeyboard = 96.0;

  final matrixKey = GlobalKey<MatrixState>();
  final appTutorials = MatrixState.tutorialOverlayController;

  late _CourseServer server;
  late Client client;
  late SharedPreferences store;
  late ValueNotifier<double> sheetHeight;
  late ValueNotifier<bool> coursePageShown;
  late GoRouter router;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('delete_space');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (methodCall) async => tempDir.path,
    );
    // Notifications allowed (1 = granted), so the page does not ask.
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (methodCall) async => 1,
    );
    messenger.allMessagesHandler = (channel, handler, message) =>
        channel.startsWith('xyz.luan/audioplayers')
        ? Future.value(const StandardMethodCodec().encodeSuccessEnvelope(null))
        : handler?.call(message);
    databaseFactory = databaseFactoryFfi;
    await GetStorage.init('env_override');
    await GetStorage.init('notifications_request_storage');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    final pangeaController = _CoursePageTestPangeaController(matrixKey);
    pangeaController.userController.initCompleter.complete();
    MatrixState.pangeaController = pangeaController;
  });

  Room adminRoom(String id, Map<String, Object?> createContent, String name) {
    final room = Room(id: id, client: client, membership: Membership.join);
    for (final (type, content) in [
      (EventTypes.RoomCreate, createContent),
      (
        EventTypes.RoomPowerLevels,
        {
          'users': {userId: 100},
        },
      ),
      (EventTypes.RoomName, {'name': name}),
    ]) {
      room.setState(
        Event(
          type: type,
          content: content,
          stateKey: '',
          senderId: userId,
          eventId: '\$$type$id',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }
    return room;
  }

  setUp(() async {
    // The course tutorials are done, so no overlay covers the page.
    MatrixState.tutorialOverlayController = TutorialOverlayController(
      progress: const FakeTutorialProgress(
        seen: {TutorialEnum.welcome, TutorialEnum.coursePlan},
      ),
    );
    server = _CourseServer(spaceId: spaceId);
    client = await getTestClient(httpClient: server);
    client.rooms.addAll([
      adminRoom(spaceId, {'type': RoomCreationTypes.mSpace}, courseName),
      adminRoom(chatId, {}, 'Homework'),
    ]);
    sheetHeight = ValueNotifier(openHeight);
    coursePageShown = ValueNotifier(true);
  });

  tearDown(() async {
    MatrixState.tutorialOverlayController = appTutorials;
    sheetHeight.dispose();
    coursePageShown.dispose();
    await client.dispose();
  });

  /// Lets the client's requests, which run on real time, answer, and the
  /// loading dialog's own timers pass.
  Future<void> letRequestsAnswer(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openCoursePage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    router = GoRouter(
      initialLocation: coursePath,
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('world map')),
        GoRoute(
          path: coursePath,
          builder: (_, _) => Scaffold(
            resizeToAvoidBottomInset: false,
            body: ValueListenableBuilder(
              valueListenable: sheetHeight,
              builder: (_, height, child) =>
                  SizedBox(height: height, child: child),
              // As the course's panel does once the course is left: the page
              // gives way to another widget.
              child: ValueListenableBuilder(
                valueListenable: coursePageShown,
                builder: (_, shown, _) => shown
                    ? ClipRect(
                        child: SpaceDetails(
                          room: client.getRoomById(spaceId)!,
                          activeTab: SpaceSettingsTabs.more,
                          expandedSection: true,
                        ),
                      )
                    : const Text('course page gone'),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _TestMatrix(
        key: matrixKey,
        clients: [client],
        store: store,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
        ),
      ),
    );
  }

  Future<void> openDeleteConfirmation(WidgetTester tester) async {
    await openCoursePage(tester);
    final deleteRow = find.text('Delete');
    await settle(tester, deleteRow);
    await letRequestsAnswer(tester);
    await tester.ensureVisible(deleteRow);
    await tester.pump();
    await tester.tap(deleteRow);
    await letRequestsAnswer(tester);
    expect(find.byType(ConfirmDeleteSpaceDialog), findsOneWidget);
  }

  Future<void> setSheetHeight(WidgetTester tester, double height) async {
    sheetHeight.value = height;
    await tester.pump();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), courseName);
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await letRequestsAnswer(tester);
  }

  void expectWorldMap() =>
      expect(router.state.uri.toString(), WorkspaceNav.clearAll());

  testWidgets('the keyboard takes the Delete row away: the room list still '
      'opens, and the course is deleted', (tester) async {
    server.childRoomIds = [chatId];
    await openDeleteConfirmation(tester);
    await setSheetHeight(tester, heightUnderKeyboard);
    expect(
      find.byType(CourseSettingsButtonsBuilder),
      findsNothing,
      reason: 'the short sheet shows only its peek',
    );
    await confirm(tester);
    await setSheetHeight(tester, openHeight);

    expect(find.byType(DeleteSpaceDialog), findsOneWidget);
    expect(server.deleted, isEmpty);

    await tester.tap(
      find.descendant(
        of: find.byType(DeleteSpaceDialog),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(DeleteSpaceDialog),
        matching: find.text('Delete'),
      ),
    );
    await letRequestsAnswer(tester);

    expect(server.deleted, [chatId, spaceId]);
    expectWorldMap();
  });

  testWidgets('the keyboard takes the Delete row away: an empty course is '
      'deleted and the app goes to the world map', (tester) async {
    await openDeleteConfirmation(tester);
    await setSheetHeight(tester, heightUnderKeyboard);
    await confirm(tester);

    expect(server.deleted, [spaceId]);
    expectWorldMap();
  });

  testWidgets('the Delete row goes away while the course is being deleted: '
      'the app still goes to the world map', (tester) async {
    server.holdDelete = Completer<void>();
    await openDeleteConfirmation(tester);
    await confirm(tester);
    expect(server.deleted, [spaceId]);
    expect(router.state.uri.path, coursePath);

    await setSheetHeight(tester, heightUnderKeyboard);
    server.holdDelete!.complete();
    await letRequestsAnswer(tester);

    expectWorldMap();
  });

  testWidgets('the course page goes away while the course is being left: '
      'the app still goes to the world map', (tester) async {
    server.holdLeave = Completer<void>();
    await openCoursePage(tester);
    final leaveRow = find.text('Leave');
    await settle(tester, leaveRow);
    await letRequestsAnswer(tester);
    await tester.ensureVisible(leaveRow);
    await tester.pump();
    await tester.tap(leaveRow);
    await letRequestsAnswer(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Leave'));
    await letRequestsAnswer(tester);
    expect(server.left, [spaceId]);
    expect(router.state.uri.path, coursePath);

    coursePageShown.value = false;
    await tester.pump();
    expect(find.byType(SpaceDetails), findsNothing);
    server.holdLeave!.complete();
    await letRequestsAnswer(tester);

    expectWorldMap();
  });

  testWidgets('a failed deletion says so and stays on the course', (
    tester,
  ) async {
    server.deleteStatus = 500;
    await openDeleteConfirmation(tester);
    await setSheetHeight(tester, heightUnderKeyboard);
    await confirm(tester);

    expect(find.byIcon(Icons.error_outline_outlined), findsOneWidget);
    await tester.tap(find.text('Close'));
    await letRequestsAnswer(tester);
    expect(router.state.uri.path, coursePath);

    // Another admin deletes the course later: this one is still told.
    final room = client.getRoomById(spaceId)!..membership = Membership.leave;
    room.setState(
      Event(
        type: EventTypes.RoomMember,
        content: {'membership': 'leave', SpaceGoneGate.deletedContentKey: true},
        stateKey: userId,
        senderId: userId,
        eventId: '\$leave',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    expect(SpaceGoneGate.reasonFor(room), SpaceGoneReason.deleted);
  });
}

/// Lists the course's chats and records each deletion; everything else goes to
/// [FakeMatrixApi].
class _CourseServer extends http.BaseClient {
  final String spaceId;
  final FakeMatrixApi _fallback = FakeMatrixApi();
  final List<String> deleted = [];
  final List<String> left = [];
  List<String> childRoomIds = [];
  int deleteStatus = 200;

  /// When set, a deletion answers only once this completes.
  Completer<void>? holdDelete;

  /// When set, leaving the course answers only once this completes.
  Completer<void>? holdLeave;

  _CourseServer({required this.spaceId});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (path.endsWith('/rooms/$spaceId/hierarchy')) {
      return _json({
        'rooms': [
          for (final id in [spaceId, ...childRoomIds])
            {
              'room_id': id,
              'name': id == spaceId ? 'Spanish 101' : 'Homework',
              'num_joined_members': 1,
              'guest_can_join': false,
              'world_readable': false,
              'children_state': <Object>[],
            },
        ],
      });
    }
    if (path.endsWith('/pangea/v1/delete_room')) {
      deleted.add(
        jsonDecode((request as http.Request).body)['room_id'] as String,
      );
      await holdDelete?.future;
      return _json({'message': 'Deleted'}, status: deleteStatus);
    }
    if (path.endsWith('/rooms/$spaceId/leave')) {
      left.add(spaceId);
      await holdLeave?.future;
      return _json({});
    }
    return _fallback.send(request);
  }

  http.StreamedResponse _json(Map<String, dynamic> body, {int status = 200}) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}
