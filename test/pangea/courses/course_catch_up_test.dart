import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_catch_up.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The course page's Catch up section (attention-badges.instructions.md,
/// "Catch up"; #10324): one standalone row per thing waiting, each with its
/// action as a button — Join on a ping, Approve on a request to join — the
/// ping first, unread chats left out, and nothing at all when nothing waits.
/// The analytics-request row is covered with its dialog in
/// `test/features/analytics_access/analytics_requests_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late SharedPreferences store;

  const userId = '@test:fakeServer.notExisting';
  const courseId = '!course:fakeServer.notExisting';
  const knockerId = '@knocker:fakeServer.notExisting';
  const knockerName = 'Kai Knocker';
  const pingerId = '@pinger:fakeServer.notExisting';
  const pingerName = 'Pia Pinger';
  const chatId = '!chat:fakeServer.notExisting';
  const activityId = 'activity-1';
  const sessionRoomId = '!session:fakeServer.notExisting';
  const afterSection = 'After the section';

  setUpAll(() async {
    // `Avatar` resolves the bot name from the environment at build time, which
    // reads GetStorage (path_provider-backed) and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('course_catch_up');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:example.org',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    // The member-actions menu reads the static controller while building its
    // profile card (level and about-me).
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
    // The rows are drawn from what a case puts in the store ([pingCourse]);
    // the store reads nothing itself.
    CoursePingStore.of(client).debugSetWaiting(const []);
  });

  tearDown(() async {
    await client.dispose();
  });

  void pingCourse({String course = courseId}) =>
      CoursePingStore.of(client).debugSetWaiting([
        CoursePing(
          courseId: course,
          activityId: activityId,
          sessionRoomId: sessionRoomId,
          senderId: pingerId,
          eventId: '\$ping',
          sentAt: DateTime.utc(2026, 1, 2),
        ),
      ]);

  void setStateEvent(
    Room room,
    String type, {
    required Map<String, Object?> content,
    String stateKey = '',
    String? senderId,
  }) => room.setState(
    Event(
      type: type,
      content: content,
      stateKey: stateKey,
      senderId: senderId ?? userId,
      eventId: '\$$type$stateKey',
      originServerTs: DateTime.now(),
      room: room,
    ),
  );

  /// A course space with [knockers] people asking to join, a coursemate who
  /// can ping it, and one joined chat holding [unread] unread messages.
  /// [ownPowerLevel] decides whether the viewer is the admin who answers the
  /// requests.
  Room courseRoom({
    int ownPowerLevel = SpaceConstants.powerLevelOfAdmin,
    int knockers = 0,
    int unread = 0,
  }) {
    final course = Room(
      id: courseId,
      client: client,
      membership: Membership.join,
    );
    // A real course room IS a space, and the SDK gates space reads on the
    // create event's type.
    setStateEvent(course, EventTypes.RoomCreate, content: {'type': 'm.space'});
    setStateEvent(
      course,
      EventTypes.RoomPowerLevels,
      content: {
        ...RoomDefaults.defaultPowerLevelsContent(),
        'users': {userId: ownPowerLevel},
      },
    );
    for (var i = 0; i < knockers; i++) {
      final id = i == 0 ? knockerId : '@knocker$i:fakeServer.notExisting';
      setStateEvent(
        course,
        EventTypes.RoomMember,
        content: {
          'membership': 'knock',
          'displayname': i == 0 ? knockerName : 'Knocker $i',
        },
        stateKey: id,
        senderId: id,
      );
    }
    setStateEvent(
      course,
      EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': pingerName},
      stateKey: pingerId,
      senderId: pingerId,
    );
    setStateEvent(
      course,
      EventTypes.SpaceChild,
      content: {
        'via': ['fakeServer.notExisting'],
      },
      stateKey: chatId,
    );

    final chat = Room(
      id: chatId,
      client: client,
      membership: Membership.join,
      notificationCount: unread,
    );
    setStateEvent(chat, EventTypes.RoomCreate, content: {});
    setStateEvent(
      chat,
      EventTypes.RoomName,
      content: {'name': 'Introductions'},
    );
    client.rooms.add(chat);
    return course;
  }

  /// Pumps the section, with one focusable control after it so Tab has
  /// somewhere to leave to. [router] records where the app is sent.
  late GoRouter router;
  Future<L10n> pumpCatchUp(
    WidgetTester tester,
    Room room, {
    double width = 360,
    double textScale = 1.0,
  }) async {
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              // The real page scrolls vertically (CourseOverview), so only
              // horizontal overflow is the section's problem to solve.
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CourseCatchUp(room: room),
                      TextButton(
                        onPressed: () {},
                        child: const Text(afterSection),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
      // Wherever the section sends the app, the test only reads the address.
      errorBuilder: (context, state) => const SizedBox.shrink(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TestMatrix(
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
    // L10n's delegate resolves from a deferred library, so the section isn't
    // in the tree until localizations finish loading.
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(CourseCatchUp)));
  }

  testWidgets('with nothing waiting the section does not render', (
    tester,
  ) async {
    await pumpCatchUp(tester, courseRoom());

    expect(find.byType(FilledButton), findsNothing);
    expect(tester.getSize(find.byType(CourseCatchUp)).height, 0);
  });

  testWidgets('an unread course chat adds no row', (tester) async {
    // Unread chats are listed in the course's Chats section and counted on
    // the Chats icon.
    await pumpCatchUp(tester, courseRoom(unread: 3));

    expect(find.text('Introductions'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(tester.getSize(find.byType(CourseCatchUp)).height, 0);
  });

  testWidgets('a ping shows who is waiting, what for, and a Join button', (
    tester,
  ) async {
    pingCourse();
    final l10n = await pumpCatchUp(tester, courseRoom());

    expect(find.byType(CoursePingBadge), findsOneWidget);
    // The plan has not hydrated here, so the activity falls back to its
    // label; the coursemate's name comes off the course's own member list.
    expect(find.text(pingerName), findsOneWidget);
    expect(find.text(l10n.pingedActivity), findsOneWidget);
    expect(find.widgetWithText(FilledButton, l10n.join), findsOneWidget);
  });

  testWidgets('Join opens the pinged activity on the session the ping named', (
    tester,
  ) async {
    pingCourse();
    final l10n = await pumpCatchUp(tester, courseRoom());

    await tester.tap(find.widgetWithText(FilledButton, l10n.join));
    await tester.pumpAndSettle();

    expect(
      router.routerDelegate.currentConfiguration.uri.toString(),
      WorkspaceNav.openCourseActivity(
        courseId,
        activityId,
        roomId: sessionRoomId,
      ),
    );
    // The row acts on the ping itself: with that session's page already
    // open, going to it again builds nothing that would.
    expect(find.widgetWithText(FilledButton, l10n.join), findsNothing);
  });

  testWidgets('another course\'s ping does not appear here', (tester) async {
    pingCourse(course: '!other:fakeServer.notExisting');
    final l10n = await pumpCatchUp(tester, courseRoom());

    expect(find.text(l10n.pingedActivity), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('an admin sees each person asking to join with Approve', (
    tester,
  ) async {
    // Every request shows: no row is held back behind an expander.
    final l10n = await pumpCatchUp(tester, courseRoom(knockers: 4));

    expect(find.text(knockerName), findsOneWidget);
    expect(find.text(l10n.knocking), findsNWidgets(4));
    expect(find.widgetWithText(FilledButton, l10n.approve), findsNWidgets(4));
    expect(find.text(l10n.loadMore), findsNothing);
  });

  testWidgets('Approve admits the person rather than opening the invite page', (
    tester,
  ) async {
    // #8939: the button used to route to the invite page to pick the user out
    // again. It has to issue the invite itself — the same `acceptKnock` the
    // member list's Approve sends.
    final room = courseRoom(knockers: 1);
    client.rooms.add(room);
    FakeMatrixApi.calledEndpoints.clear();
    final l10n = await pumpCatchUp(tester, room);

    await tester.tap(find.text(l10n.approve));
    // Not pumpAndSettle: the approve runs behind a loading dialog whose
    // spinner never stops animating.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(
      FakeMatrixApi.calledEndpoints.keys.any(
        (endpoint) => endpoint.endsWith('/invite'),
      ),
      isTrue,
    );
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
  });

  testWidgets('the avatar of a person asking to join is a tap target', (
    tester,
  ) async {
    // #8462: the avatar opens the shared member-actions menu — profile, a DM
    // and Deny — so an admin can vet a stranger or turn them away. The menu's
    // own contents belong to `showMemberActionsPopupMenu`; what this row owns
    // is that the avatar is wired to it at all.
    await pumpCatchUp(tester, courseRoom(knockers: 1));

    final avatarTap = tester.widget<InkWell>(
      find.ancestor(of: find.byType(Avatar), matching: find.byType(InkWell)),
    );
    expect(avatarTap.onTap, isNotNull);
  });

  testWidgets('a non-admin sees no request to join', (tester) async {
    final l10n = await pumpCatchUp(
      tester,
      courseRoom(ownPowerLevel: 0, knockers: 1),
    );

    expect(find.text(l10n.approve), findsNothing);
    expect(find.text(knockerName), findsNothing);
  });

  testWidgets('the ping leads the requests to join', (tester) async {
    // The ping is the only row with a clock on it.
    pingCourse();
    final l10n = await pumpCatchUp(tester, courseRoom(knockers: 2));

    expect(
      tester.getTopLeft(find.text(l10n.join)).dy,
      lessThan(tester.getTopLeft(find.text(l10n.approve).first).dy),
    );
  });

  testWidgets('an answered request leaves and the others stay in place', (
    tester,
  ) async {
    final room = courseRoom(knockers: 3);
    final l10n = await pumpCatchUp(tester, room);
    final firstRowTop = tester.getTopLeft(find.text(knockerName)).dy;
    final secondRowTop = tester.getTopLeft(find.text('Knocker 1')).dy;

    // The middle person is let in: an approval turns the knock into an
    // invite.
    final answered = Event(
      type: EventTypes.RoomMember,
      content: {'membership': 'invite', 'displayname': 'Knocker 1'},
      stateKey: '@knocker1:fakeServer.notExisting',
      senderId: userId,
      eventId: '\$answered',
      originServerTs: DateTime.now(),
      room: room,
    );
    room.setState(answered);
    client.onRoomState.add((roomId: room.id, state: answered));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    // The row above has not moved, and the one below has taken the gap.
    expect(find.text('Knocker 1'), findsNothing);
    expect(find.text(l10n.approve), findsNWidgets(2));
    expect(tester.getTopLeft(find.text(knockerName)).dy, firstRowTop);
    expect(tester.getTopLeft(find.text('Knocker 2')).dy, secondRowTop);
  });

  testWidgets('the last row keeps a gap from what follows the section', (
    tester,
  ) async {
    await pumpCatchUp(tester, courseRoom(knockers: 2));

    final section = tester.getRect(find.byType(CourseCatchUp));
    // The last row's own gold box: under it come the gap every row has and
    // the section's.
    final lastRow = tester.getRect(
      find
          .ancestor(
            of: find.text('Knocker 1'),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(section.bottom - lastRow.bottom, 8 + CourseCatchUp.bottomGap);
  });

  testWidgets('the button sits beside the text when its word fits', (
    tester,
  ) async {
    final l10n = await pumpCatchUp(tester, courseRoom(knockers: 1));

    final name = tester.getRect(find.text(knockerName));
    final button = tester.getRect(find.text(l10n.approve));
    expect(button.left, greaterThan(name.right));
    expect(button.top, lessThan(name.bottom + 20));
  });

  // A RenderFlex overflow throws in tests, so these fail loudly if a row
  // stops fitting. 288 is a 320 screen less the page's side padding; 200
  // stands in for a language with long button words.
  for (final width in const [288.0, 200.0]) {
    testWidgets('a button too wide for ${width.round()} goes under the text, '
        'its word whole', (tester) async {
      pingCourse();
      final l10n = await pumpCatchUp(
        tester,
        courseRoom(knockers: 2),
        width: width,
        textScale: 2.0,
      );

      expect(tester.takeException(), isNull);
      expect(find.text(l10n.approve), findsNWidgets(2));
      final name = tester.getRect(find.text(knockerName));
      final button = tester.getRect(find.text(l10n.approve).first);
      expect(button.top, greaterThanOrEqualTo(name.bottom));
      // One line where the row is wide enough for the word at all.
      if (width == 288.0) {
        expect(button.height, tester.getSize(find.text(l10n.join)).height);
      }
    });
  }

  // The rows have no fixed count, so they are one Tab stop: the arrow keys
  // walk every control in reading order, across the kinds of row
  // (accessibility.instructions.md, "One Tab stop per list").
  testWidgets('the rows are one Tab stop, walked by the arrows', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    pingCourse();
    final l10n = await pumpCatchUp(tester, courseRoom(knockers: 2));

    /// The label of the node assistive tech is on.
    String focusedLabel() => tester.semantics
        .simulatedAccessibilityTraversal()
        .where((n) => n.flagsCollection.isFocused == Tristate.isTrue)
        .map((n) => n.getSemanticsData().label)
        .join('|');

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    // Each button says whose row it is: several rows carry the same word.
    final approveFirst = '${l10n.approve}: $knockerName';
    final approveSecond = '${l10n.approve}: Knocker 1';

    // Tab lands on the first row's button.
    await press(LogicalKeyboardKey.tab);
    expect(focusedLabel(), '${l10n.join}: ${l10n.pingedActivity}');

    // Each row is an item of its own, read with its own text.
    final spoken = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((n) => n.getSemanticsData().label)
        .toList();
    printOnFailure('$spoken');
    expect(spoken, contains('$knockerName\n${l10n.knocking}'));

    // Down walks on into the requests to join: avatar, then Approve, per row.
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), knockerName);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), approveFirst);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), 'Knocker 1');
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), approveSecond);

    // The walk stops at the last control, with no wrap.
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), approveSecond);

    // Tab leaves the rows in one press.
    await press(LogicalKeyboardKey.tab);
    expect(focusedLabel(), afterSection);
    handle.dispose();
  });
}
