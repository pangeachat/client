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
import 'package:fluffychat/routes/courses/course_objectives/objective_progress_circles.dart';
import 'package:fluffychat/routes/world/left_panel/course_card_reveal.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_close_button.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../quests/quest_outline_fixtures.dart';
import '../settle_participants.dart';

/// #10221 — opening the course card from its collapsed bar mounts the card
/// over the course the bar just read. While the card starts to grow, all it
/// shows is its peek: the bar's own body, the Can-Do circles. The card's
/// first frame must draw them as the bar's last frame did; an empty row
/// there blinks the circles at the start of every expand.

/// Skips `initMatrix()` — the card only wants a routed, localized subtree
/// with a client on it.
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
    // The L10n delegate resolves asynchronously, so the card's first frame
    // is a pump or two in. The test stops ON that frame.
    final header = find.byType(SpaceDetailsHeader);
    for (var i = 0; i < 10 && header.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final peekCircles = find.descendant(
      of: find.byType(CoursePeekProgressBar),
      matching: find.byType(ObjectiveProgressCircles),
    );
    expect(
      tester.widget<ObjectiveProgressCircles>(peekCircles).items,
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
}
