import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/course_access/course_access.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/course_access_sheet.dart';
import 'package:fluffychat/routes/chat/chat_details/course_header_actions.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_overview.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_participants_preview.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/widgets/layouts/cavity_controls.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../settle_participants.dart';
import '../tutorials/fake_tutorial_progress.dart';

/// The "Who can join?" row in a course's More section reads the course's
/// setting when the page opens. Another admin or device can change it while
/// the page stays open, so tapping the row reads it again: the sheet opens on
/// what the course has now, and Done applies a choice that differs from that
/// (joining-courses.instructions.md § Course access).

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
  final matrixKey = GlobalKey<MatrixState>();
  final appTutorials = MatrixState.tutorialOverlayController;

  late _DirectoryServer server;
  late Client client;
  late Room room;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('course_access_more');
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

  setUp(() async {
    // The course tutorials are done, so no overlay covers the page.
    MatrixState.tutorialOverlayController = TutorialOverlayController(
      progress: const FakeTutorialProgress(
        seen: {TutorialEnum.welcome, TutorialEnum.coursePlan},
      ),
    );
    server = _DirectoryServer();
    client = await getTestClient(httpClient: server);
    room = Room(id: spaceId, client: client, membership: Membership.join);
    for (final (type, content) in [
      (EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
      (
        EventTypes.RoomPowerLevels,
        {
          'users': {userId: 100},
        },
      ),
      (EventTypes.RoomJoinRules, {'join_rule': 'knock'}),
    ]) {
      room.setState(
        Event(
          type: type,
          content: content,
          stateKey: '',
          senderId: userId,
          eventId: '\$$type',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }
    client.rooms.add(room);
  });

  tearDown(() async {
    MatrixState.tutorialOverlayController = appTutorials;
    await client.dispose();
  });

  /// Lets the client's requests, which run on real time, answer.
  Future<void> letRequestsAnswer(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  Future<void> openMoreSection(
    WidgetTester tester, {
    bool expanded = true,
    Size screen = const Size(1280, 800),
    Widget? closeButton,
    Finder? until,
    TextDirection textDirection = TextDirection.ltr,
    Widget Function(Widget child)? wrap,
  }) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SizedBox(
              width: math.min(600, screen.width),
              height: 700,
              child: (wrap ?? (child) => child)(
                SpaceDetails(
                  room: room,
                  activeTab: SpaceSettingsTabs.more,
                  expandedSection: expanded,
                  embeddedCloseButton: closeButton,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      TestMatrix(
        key: matrixKey,
        clients: [client],
        store: store,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) =>
              Directionality(textDirection: textDirection, child: child!),
        ),
      ),
    );
    await settle(tester, until ?? find.text('Who can join?'));
    await letRequestsAnswer(tester);
  }

  testWidgets(
    'a change made elsewhere since the page opened: the sheet opens on it, '
    'and picking the earlier setting applies it',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      server.visibility = 'public';
      await openMoreSection(tester);
      expect(find.text('Approval required'), findsOneWidget);

      // Another admin unlists the course; the join rule stays knock.
      server.visibility = 'private';

      await tester.tap(find.text('Who can join?'));
      await letRequestsAnswer(tester);
      await tester.pumpAndSettle();
      expect(find.byType(CourseAccessSheet), findsOneWidget);
      expect(
        tester
            .widget<RadioGroup<CourseAccess>>(
              find.byType(RadioGroup<CourseAccess>),
            )
            .groupValue,
        CourseAccess.private,
        reason: 'the sheet shows the course now',
      );

      await tester.tap(find.text('Approval required').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await letRequestsAnswer(tester);
      await tester.pumpAndSettle();

      expect(server.writes, ['directory:public']);
    },
  );

  testWidgets(
    'a Protected course: the row and the sheet show Protected, and Done '
    'writes nothing',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      room.setState(
        Event(
          type: PangeaEventTypes.courseManagement,
          content: {'protected': true},
          stateKey: '',
          senderId: userId,
          eventId: '\$management',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      server.visibility = 'private';
      await openMoreSection(tester);
      expect(find.text('Protected'), findsOneWidget);
      expect(find.text('Private'), findsNothing);

      await tester.tap(find.text('Who can join?'));
      await letRequestsAnswer(tester);
      await tester.pumpAndSettle();
      expect(find.byType(CourseAccessSheet), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Protected').last)
            .selected,
        isTrue,
      );

      await tester.tap(find.text('Public').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await letRequestsAnswer(tester);
      await tester.pumpAndSettle();

      expect(find.byType(CourseAccessSheet), findsNothing);
      expect(server.writes, isEmpty);
    },
  );

  testWidgets(
    'the sheet opens on the join rule the server has, not a stale synced one',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      server.visibility = 'public';
      await openMoreSection(tester);
      expect(find.text('Approval required'), findsOneWidget);

      // Another admin opens the course to anyone; this client has not synced
      // it, so the room's state still says knock.
      server.joinRule = 'public';

      await tester.tap(find.text('Who can join?'));
      await letRequestsAnswer(tester);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RadioGroup<CourseAccess>>(
              find.byType(RadioGroup<CourseAccess>),
            )
            .groupValue,
        CourseAccess.public,
      );
    },
  );

  void setTopic(String topic) => room.setState(
    Event(
      type: EventTypes.RoomTopic,
      content: {'topic': topic},
      stateKey: '',
      senderId: userId,
      eventId: '\$topic',
      originServerTs: DateTime.now(),
      room: room,
    ),
  );

  testWidgets(
    'for a member, Invite is in the Participants header and the description '
    'is in More',
    (tester) async {
      setTopic('Our class.');
      await openMoreSection(tester, expanded: false);

      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      // Invite shows its label in the Participants heading, and only there.
      expect(find.text('Invite'), findsOneWidget, reason: 'no row in More');
      final invite = tester.getCenter(find.text('Invite')).dy;
      expect(invite, greaterThan(top('Participants') - 24));
      expect(invite, lessThan(top('More')));
      // The description is a tile of its own in More, under its title.
      expect(top('Course description'), greaterThan(top('More')));
      expect(top('Our class.'), greaterThan(top('Course description')));
      expect(top('Who can join?'), greaterThan(top('Our class.')));
    },
  );

  testWidgets('before joining, the description leads the page', (tester) async {
    room.membership = Membership.invite;
    setTopic('Our class.');
    await openMoreSection(
      tester,
      expanded: false,
      until: find.text('Our class.'),
    );

    expect(
      tester.getTopLeft(find.text('Our class.')).dy,
      lessThan(tester.getTopLeft(find.text('Participants')).dy),
    );
  });

  // The description is shown whole on the page, with no "Show more": a long
  // one scrolls with the page, at the default text size and at 3x.
  for (final textScale in [1.0, 3.0]) {
    for (final joined in [true, false]) {
      testWidgets('a very long description shows whole and scrolls with '
          'the page, ${joined ? 'in More' : 'before joining'}, at '
          '${textScale}x text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final topic = List.filled(60, 'We meet twice a week.').join(' ');
        if (!joined) room.membership = Membership.invite;
        setTopic(topic);
        await openMoreSection(
          tester,
          expanded: false,
          screen: const Size(390, 800),
          until: find.text(topic),
        );
        expect(tester.takeException(), isNull);

        final description = find.text(topic);
        expect(description, findsOneWidget);
        expect(find.text('Show more'), findsNothing);
        expect(find.text('Show less'), findsNothing);
        final text = tester.widget<Text>(description);
        expect(text.maxLines, isNull);
        expect(text.overflow, isNull);
        // Every line is laid out: none is cut.
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: description, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        // Taller than the page can show at once, so it must scroll.
        expect(tester.getSize(description).height, greaterThan(700.0));

        final scrollable = find
            .descendant(
              of: find.byType(CourseOverview),
              matching: find.byType(Scrollable),
            )
            .first;
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.maxScrollExtent, greaterThan(0.0));
        final before = tester.getRect(description).top;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(tester.getRect(description).top, lessThan(before));
        expect(tester.takeException(), isNull);
      });
    }
  }

  // On a phone the open sheet covers the map, so Focus on map drops it to
  // its peek first; a sheet already at its peek is left there.
  for (final (name, open) in [
    ('collapses the open sheet first', true),
    ('leaves a sheet at its peek alone', false),
  ]) {
    testWidgets('Focus on map $name', (tester) async {
      var toggles = 0;
      final expanded = ValueNotifier<bool>(open);
      addTearDown(expanded.dispose);
      await openMoreSection(
        tester,
        expanded: false,
        screen: const Size(390, 800),
        wrap: (child) => CavityControls(
          expandToFull: () {},
          toggleCollapse: () => toggles++,
          expanded: expanded,
          child: child,
        ),
      );
      // This course has nothing on the map, so the button itself is not
      // drawn; the step the header gives it to run first is what is under
      // test (the button's own order is in course_header_actions_test.dart).
      final beforeFocus = tester
          .widget<CourseHeaderActions>(find.byType(CourseHeaderActions))
          .beforeFocus;
      expect(beforeFocus, isNotNull);
      await tester.runAsync(beforeFocus!);
      expect(toggles, open ? 1 : 0);
    });
  }

  testWidgets('on a phone an X leads the title row and leaves the course, '
      'and the sheet shows no collapse control of its own', (tester) async {
    const close = Key('close');
    await openMoreSection(
      tester,
      expanded: false,
      screen: const Size(390, 800),
      closeButton: const SizedBox(key: close, width: 48, height: 48),
    );
    // The sheet moves by drag and scroll, so its collapse control is not
    // drawn.
    expect(find.byKey(close), findsNothing);
    final header = find.byType(PanelHeader);
    final x = find.descendant(
      of: header,
      matching: find.widgetWithIcon(IconButton, Icons.close),
    );
    expect(x, findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(
      tester.getRect(x).right,
      lessThanOrEqualTo(
        tester
            .getRect(
              find.descendant(of: header, matching: find.byType(Text)).first,
            )
            .left,
      ),
    );
  });

  testWidgets('on a wide screen the card keeps its collapse control, at the '
      'end of the title row', (tester) async {
    const close = Key('close');
    await openMoreSection(
      tester,
      expanded: false,
      closeButton: const SizedBox(key: close, width: 48, height: 48),
    );
    final title = tester.getRect(find.byType(PanelHeader));
    expect(
      tester.getRect(find.byKey(close)).right,
      moreOrLessEquals(title.right - PanelHeader.horizontalPadding),
    );
    expect(
      find.descendant(
        of: find.byType(PanelHeader),
        matching: find.widgetWithIcon(IconButton, Icons.close),
      ),
      findsOneWidget,
    );
  });

  // Everything in the page's sections starts at one leading edge: where the
  // icons of the Chats and More sections' list tiles start.
  for (final (name, screen) in [
    ('the wide card', const Size(1280, 800)),
    ('the phone sheet', const Size(390, 800)),
  ]) {
    for (final direction in TextDirection.values) {
      testWidgets('in $name, ${direction.name}, the sections share the '
          'list tiles\' leading edge', (tester) async {
        setTopic('Our class.');
        await openMoreSection(
          tester,
          expanded: false,
          screen: screen,
          textDirection: direction,
        );
        final rtl = direction == TextDirection.rtl;
        double leading(Finder finder) {
          final rect = tester.getRect(finder);
          return rtl ? rect.right : rect.left;
        }

        final page = tester.getRect(find.byType(CourseOverview));
        final edge = rtl
            ? page.right - SpaceDetailsContent.contentPadding.right
            : page.left + SpaceDetailsContent.contentPadding.left;

        // The tiles' own icons: the description's and a setting's.
        final tileIcons = [
          find.byIcon(Icons.notes_outlined),
          find
              .descendant(
                of: find.widgetWithText(ListTile, 'Who can join?'),
                matching: find.byType(Icon),
              )
              .first,
        ];
        for (final icon in tileIcons) {
          expect(leading(icon), moreOrLessEquals(edge, epsilon: 0.5));
        }

        // Each section's heading glyph.
        for (final icon in [
          Icons.map_outlined,
          Icons.group_outlined,
          Icons.settings_outlined,
        ]) {
          expect(
            // A setting's tile may reuse a heading's glyph further down.
            leading(find.byIcon(icon).first),
            moreOrLessEquals(edge, epsilon: 0.5),
            reason: '$icon',
          );
        }
        // The Participants section's content, whose first card starts at
        // its own edge (course_participants_preview_test.dart).
        expect(
          leading(find.byType(CourseParticipantsPreview)),
          moreOrLessEquals(edge, epsilon: 0.5),
        );
      });
    }
  }
}

/// Answers the course's directory listing from [visibility] and records the
/// access writes; everything else goes to [FakeMatrixApi].
class _DirectoryServer extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();
  final List<String> writes = [];
  String visibility = 'private';

  /// The course's join rule on the server, which the synced state can lag.
  String joinRule = 'knock';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (path.contains('/directory/list/room/')) {
      if (request.method == 'PUT') {
        visibility =
            jsonDecode((request as http.Request).body)['visibility'] as String;
        writes.add('directory:$visibility');
        return _json({});
      }
      return _json({'visibility': visibility});
    }
    if (path.contains('/state/m.room.join_rules')) {
      if (request.method == 'PUT') {
        joinRule =
            jsonDecode((request as http.Request).body)['join_rule'] as String;
        writes.add('join_rules');
        return _json({'event_id': '\$new'});
      }
      return _json({'join_rule': joinRule});
    }
    return _fallback.send(request);
  }

  http.StreamedResponse _json(Map<String, dynamic> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        200,
        headers: {'content-type': 'application/json'},
      );
}
