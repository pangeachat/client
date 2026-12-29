import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_participants_preview.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/world/course_context_bar.dart';
import 'package:fluffychat/routes/world/left_panel/course_card_reveal.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_close_button.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../quests/quest_outline_fixtures.dart';
import '../settle_participants.dart';

/// #10221 — opening the course card from its collapsed bar mounts the card
/// over the course the bar just read. While the card starts to grow, all it
/// shows is its peek: the bar's own body, the Can-Do stars. The card's
/// first frame must draw them as the bar's last frame did; an empty row
/// there blinks the circles at the start of every expand.

/// The card's course-plan section asks the controller for the live
/// [MatrixState], where the base fake's `noSuchMethod` null would throw.
class _CardTestPangeaController extends FakePangeaController {
  final GlobalKey<MatrixState> matrixKey;

  _CardTestPangeaController(this.matrixKey);

  @override
  MatrixState get matrixState => matrixKey.currentState!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spaceId = '!course:fakeServer.notExisting';
  final matrixKey = GlobalKey<MatrixState>();

  late Client client;
  late Room room;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('course_card_frame');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (methodCall) async => tempDir.path,
    );
    // The card's post-frame notification nudge asks permission_handler; a
    // granted answer (1) makes it return before any dialog.
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (methodCall) async => 1,
    );
    // The Can-Do circles are buttons whose click sound builds an audioplayers
    // player, which has no platform here; its channels carry a per-player id.
    messenger.allMessagesHandler = (channel, handler, message) =>
        channel.startsWith('xyz.luan/audioplayers')
        ? Future.value(const StandardMethodCodec().encodeSuccessEnvelope(null))
        : handler?.call(message);
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = _CardTestPangeaController(matrixKey);
  });

  setUp(() async {
    client = await getTestClient();
    room = Room(id: spaceId, client: client, membership: Membership.join);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(room, EventTypes.RoomName, {'name': 'Español 101'});
    putPowerLevels(room);
    putState(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-1', l2: 'es').toJson(),
    );
    giveCourseItsList(room, {'lo-1': [], 'lo-2': []});
    client.rooms.add(room);
    // The learner's XP is read, as it is long before they open a card.
    MissionXpCache.instance.seed();
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  testWidgets('its first frame draws the circles the bar already read', (
    tester,
  ) async {
    // The bar's read of its course, through the course's own list.
    final rules = room.courseListRules;
    await tester.runAsync(
      () => QuestRepo.outline(
        'quest-1',
        courseRoomId: spaceId,
        courseLoIds: rules.missions!.allLoIds,
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      ),
    );

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      initialLocation: '/?c=${Uri.encodeComponent(spaceId)}&left=course',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 600,
                height: 600,
                child: CourseCardReveal(
                  animateIn: true,
                  child: SpaceDetails(
                    room: room,
                    embeddedCloseButton: LeftPanelCloseButton(
                      token: const CoursePanelToken(),
                      currentUri: state.uri,
                      foldedOver: false,
                      isColumnMode: true,
                    ),
                  ),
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
        ),
      ),
    );
    // The L10n delegate resolves asynchronously, so the card's first frame
    // is a pump or two in. The test stops ON that frame.
    final header = find.byType(SpaceDetailsHeader);
    for (var i = 0; i < 10 && header.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final peekStars = find.descendant(
      of: find.byType(CoursePeekProgressBar),
      matching: find.byType(ObjectiveStarRow),
    );
    expect(
      tester.widget<ObjectiveStarRow>(peekStars).items,
      hasLength(2),
      reason: 'the incoming card must not draw an empty row',
    );

    // Let the card's own reads finish, so none outlives the test. The next
    // activity's glow pulses for as long as motion is on, so nothing would
    // settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await settle(tester, find.byType(CourseParticipantsPreview));
  });

  // The card shrinks to the bar's height and the bar takes over. The fading
  // peek sits directly under the header, as the bar sets its own, so the
  // stars do not step up or down on the frame the bar replaces the card.
  testWidgets('shrunk to the bar\'s height, the peek\'s stars are where the '
      'bar draws them', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // The next activity's glow pulses for as long as motion is on, so
    // nothing would settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    Future<void> pumpHost(String left, GoRouterWidgetBuilder builder) =>
        tester.pumpWidget(
          TestMatrix(
            key: matrixKey,
            clients: [client],
            store: store,
            child: MaterialApp.router(
              // A new router each time, so the second host replaces the first.
              key: ValueKey(left),
              routerConfig: GoRouter(
                initialLocation:
                    '/?c=${Uri.encodeComponent(spaceId)}&left=$left',
                routes: [GoRoute(path: '/', builder: builder)],
              ),
              locale: const Locale('en'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
            ),
          ),
        );

    // The open card, fully revealed, then shrunk back to the bar's height.
    await pumpHost(
      'course',
      (context, state) => Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 600,
            height: 600,
            child: CourseCardReveal(
              animateIn: false,
              child: SpaceDetails(
                room: room,
                embeddedCloseButton: LeftPanelCloseButton(
                  token: const CoursePanelToken(),
                  currentUri: state.uri,
                  foldedOver: false,
                  isColumnMode: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester, find.byType(CourseParticipantsPreview));
    final reveal = tester.state<CourseCardRevealState>(
      find.byType(CourseCardReveal),
    );
    final collapsed = reveal.collapse();
    await tester.pumpAndSettle();
    expect(await collapsed, isTrue);
    expect(reveal.progress.value, 0.0);
    expect(tester.takeException(), isNull);

    final peekStars = find.descendant(
      of: find.byType(CoursePeekProgressBar),
      matching: find.byType(ObjectiveStarRow),
    );
    expect(peekStars, findsOneWidget);
    Rect header() => tester.getRect(find.byType(PanelHeader).first);
    final cardStars = tester.getRect(peekStars);
    final cardHeader = header();

    // The bar that takes the card's place.
    await pumpHost(
      'chats',
      (context, state) => const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 600,
            child: CourseContextBar(spaceId: spaceId),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CourseCardReveal), findsNothing);
    final barStars = tester.getRect(
      find.descendant(
        of: find.byType(CourseContextBar),
        matching: find.byType(ObjectiveStarRow),
      ),
    );
    final barHeader = header();

    // Under the header by the same amount, and so at the same y once the
    // bar stands where the card stood; the same x as well.
    expect(
      cardStars.top - cardHeader.bottom,
      moreOrLessEquals(barStars.top - barHeader.bottom, epsilon: 0.5),
    );
    expect(
      cardStars.left - cardHeader.left,
      moreOrLessEquals(barStars.left - barHeader.left, epsilon: 0.5),
    );
    // The card keeps its floating margin, which this bare bar has not, so
    // only the row's height is compared.
    expect(cardStars.height, barStars.height);
  });
}
