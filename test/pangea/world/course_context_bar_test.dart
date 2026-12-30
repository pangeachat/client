import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/chat/chat_details/course_header_actions.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_kinds_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
import 'package:fluffychat/routes/world/course_context_bar.dart';
import 'package:fluffychat/routes/world/left_panel/floor_chevron.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../quests/quest_outline_fixtures.dart';

/// #8736 — with a course selected and its panel closed, the map's search slot
/// carries the course context bar instead: the scoped map has to say WHICH
/// course scopes it, or a learner starts a course activity believing they are
/// on the world map. The bar is the closed panel's header — name, actions,
/// progress — and it is the way back into the card, so:
///
/// - it names the selected course and shows that course's progress,
/// - tapping it (anywhere but its actions) reopens the course card over the
///   same `?c=` context,
/// - it carries NO close control: `?c=` is cleared by the World control, never
///   by dismissing the thing that reports it.
///
/// #8866 — it is the open card's header with the panel shut, geometrically:
/// the chevron trails the title beside the actions, the title and the
/// progress track share the header's content inset (the track ends where the
/// buttons end), it stands exactly the height the card's reveal starts from,
/// and docked above an activity plan it drops the actions the plan repeats.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  const spaceId = '!course:fakeServer.notExisting';
  const courseName = 'Español 101';

  late Client client;
  late SharedPreferences store;
  late GoRouter router;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('course_context_bar');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: EventTypes.RoomName,
        content: {'name': courseName},
        stateKey: '',
        senderId: userId,
        eventId: '\$name',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    client.rooms.add(room);
  });

  tearDown(() async {
    await client.dispose();
  });

  /// The bar as the map mounts it: a course-scoped workspace (`?c=`) with no
  /// course panel in `?left=` — the state it exists for — on a wide screen,
  /// the only form factor that has a bar.
  Future<void> pumpBar(
    WidgetTester tester, {
    bool showActions = true,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    router = GoRouter(
      initialLocation: '/?c=${Uri.encodeComponent(spaceId)}&left=chats',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 600,
                child: CourseContextBar(
                  spaceId: spaceId,
                  showActions: showActions,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      TestMatrix(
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
    // The L10n delegate resolves asynchronously — a single pumped frame leaves
    // the Localizations subtree empty, which would pass the negative case here
    // for the wrong reason.
    if (settle) await tester.pumpAndSettle();
  }

  /// A two-Mission course (lo-1 → a1, lo-2 → b1, three goals each) whose
  /// outline the bar's loader reads.
  Room stubTwoMissionCourse() {
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
    addTearDown(() {
      QuestRepo.debugBuildOutline = null;
      QuestRepo.resetOutlineCacheForTest();
      QuestObjectivesLoader(client: client)
        ..progression.value = ProgressionResolution.empty
        ..dispose();
    });
    final room = client.getRoomById(spaceId)!;
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(room);
    putState(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-1', l2: 'es').toJson(),
    );
    giveCourseItsList(room, {'lo-1': [], 'lo-2': []});
    return room;
  }

  testWidgets('names the selected course and shows its progress', (
    tester,
  ) async {
    await pumpBar(tester);

    expect(find.text(courseName), findsOneWidget);
    expect(find.byType(ObjectiveStarRow), findsOneWidget);
  });

  /// #10221 — collapsing the card mounts this bar over the course the card
  /// just read. The bar asked for that outline only after its first frame,
  /// so its Can-Do stars were empty on that frame and back on the next:
  /// the blink on every collapse. The card's read is in the outline memo, so
  /// the bar's first frame must already draw it. The test stops ON that
  /// frame: settling would let a late rebuild pass.
  testWidgets('its first frame draws the stars the card already read', (
    tester,
  ) async {
    stubTwoMissionCourse();
    final card = QuestObjectivesLoader(client: client);
    addTearDown(card.dispose);
    await tester.runAsync(
      () => card.loadOutline('quest-1', courseRoomId: spaceId),
    );

    await pumpBar(tester, settle: false);
    // The L10n delegate resolves asynchronously, so the bar's first frame is
    // a pump or two in.
    final stars = find.byType(ObjectiveStarRow);
    for (var i = 0; i < 10 && stars.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(
      tester.widget<ObjectiveStarRow>(stars).items,
      hasLength(2),
      reason: 'the incoming bar must not draw an empty row',
    );
  });

  testWidgets('tapping it reopens the course card over the same context', (
    tester,
  ) async {
    await pumpBar(tester);

    await tester.tap(find.text(courseName));
    await tester.pumpAndSettle();

    final uri = router.routerDelegate.currentConfiguration.uri;
    expect(
      parseOpenPanels(uri).left.any((t) => t.type == PanelTypesEnum.course),
      isTrue,
      reason: 'the bar is the way back into the course card',
    );
    // The context is a scope, not a panel: reopening the card must not disturb
    // it (routing.instructions.md → The course context).
    expect(activeSpaceIdFor(uri), spaceId);
  });

  testWidgets('its X, the open card\'s own, leaves the course for the map '
      'with no course selected', (tester) async {
    await pumpBar(tester);

    final x = find.widgetWithIcon(IconButton, Icons.close);
    expect(x, findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    // It leads the header, before the course's name.
    expect(
      tester.getRect(x).right,
      lessThanOrEqualTo(tester.getRect(find.text(courseName)).left),
    );

    await tester.tap(x);
    await tester.pumpAndSettle();
    final uri = router.routerDelegate.currentConfiguration.uri;
    expect(activeSpaceIdFor(uri), isNull);
    expect(
      parseOpenPanels(uri).left.any((t) => t.type == PanelTypesEnum.course),
      isFalse,
      reason: 'the X leaves the course; it does not reopen its card',
    );
  });

  testWidgets('its chevron trails the title, beside the actions (#8866)', (
    tester,
  ) async {
    await pumpBar(tester);

    final chevron = tester.getCenter(find.byType(ChevronToggle));
    expect(chevron.dx, greaterThan(tester.getCenter(find.text(courseName)).dx));
    expect(
      chevron.dx,
      greaterThan(tester.getCenter(find.byType(CourseHeaderActions)).dx),
      reason: 'the chevron is the header\'s last control',
    );
  });

  testWidgets('the X and the chevron keep the header\'s inset, and the stars '
      'the sections\' shared edge', (tester) async {
    stubTwoMissionCourse();
    await pumpBar(tester);

    final bar = tester.getRect(find.byType(CourseContextBar));
    final title = tester.getRect(find.text(courseName));
    final x = tester.getRect(find.byIcon(Icons.close));
    final stars = tester.getRect(find.byType(ObjectiveStarRow));
    final firstStar = tester.getRect(find.byType(RoundedMark).first);
    final glyph = tester.getRect(
      find.descendant(
        of: find.byType(ChevronToggle),
        matching: find.byIcon(Icons.expand_more),
      ),
    );
    // The X's glyph is at the header's inset, as the open card's is, over
    // where the open page's heading icons start.
    expect(
      x.left,
      moreOrLessEquals(bar.left + PanelHeader.contentInset, epsilon: 0.5),
    );
    expect(title.left, greaterThanOrEqualTo(x.right));
    // The first star itself starts where the open page's sections do.
    expect(
      firstStar.left,
      moreOrLessEquals(
        bar.left + SpaceDetailsContent.contentPadding.start,
        epsilon: 0.5,
      ),
    );
    // The row never runs past the sections' trailing edge.
    expect(
      stars.right,
      lessThanOrEqualTo(bar.right - SpaceDetailsContent.contentPadding.end),
    );
    expect(glyph.right, bar.right - PanelHeader.contentInset);
  });

  testWidgets('stands exactly the height the card\'s reveal starts from', (
    tester,
  ) async {
    await pumpBar(tester);

    expect(
      tester.getSize(find.byType(CourseContextBar)).height,
      CourseContextBar.height,
    );
  });

  for (final textScale in [1.3, 2.0, 3.0]) {
    testWidgets('at ${textScale}x text it is the height the reveal uses', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpBar(tester);
      expect(tester.takeException(), isNull);

      final bar = find.byType(CourseContextBar);
      final height = tester.getSize(bar).height;
      expect(
        height,
        moreOrLessEquals(
          CourseContextBar.heightOf(tester.element(bar)),
          epsilon: 0.5,
        ),
      );
      // The Can-Do's line has room to spare at the default size, so the bar
      // only starts to grow once the text outgrows it.
      expect(
        height,
        textScale >= 2.0
            ? greaterThan(CourseContextBar.height)
            : greaterThanOrEqualTo(CourseContextBar.height),
      );
    });
  }

  // The collapsed bar is the top of the open course page, built from the
  // same widgets: the stars, the Can-Do's line and its one progress bar,
  // with no section heading and nothing of the activity row.
  testWidgets('shows the Can-Do on show as the open page does: stars, its '
      'line and its bar, with no Itinerary heading', (tester) async {
    stubTwoMissionCourse();
    await pumpBar(tester);

    final bar = tester.getRect(find.byType(CourseContextBar));
    final peek = find.byType(CourseItineraryPeek);
    expect(peek, findsOneWidget);
    Finder inPeek(Finder finder) => find.descendant(of: peek, matching: finder);

    expect(inPeek(find.byType(ObjectiveStarRow)), findsOneWidget);
    expect(inPeek(find.byType(MissionCard)), findsOneWidget);
    expect(inPeek(find.byType(MissionXpBar)), findsOneWidget);
    expect(find.text('Itinerary'), findsNothing);
    expect(find.byType(CourseSectionHeader), findsNothing);
    expect(find.byType(ActivityCarousel), findsNothing);

    // The Can-Do's own line names it.
    final statement = find.descendant(
      of: find.byType(MissionCard),
      matching: find.byType(TranslatingTitle),
    );
    expect(statement, findsOneWidget);

    // Top to bottom, and all of it inside the bar: stars, line, bar.
    final stars = tester.getRect(find.byType(ObjectiveStarRow));
    final line = tester.getRect(statement);
    final xpBar = tester.getRect(find.byType(MissionXpBar));
    expect(line.top, greaterThanOrEqualTo(stars.bottom));
    expect(xpBar.top, greaterThanOrEqualTo(line.bottom));
    expect(xpBar.bottom, lessThanOrEqualTo(bar.bottom));
    // Tight under the header.
    expect(
      stars.top - tester.getRect(find.byType(PanelHeader)).bottom,
      lessThanOrEqualTo(4.0),
    );

    // The line and the bar start where the first star does.
    final edge = bar.left + SpaceDetailsContent.contentPadding.start;
    expect(xpBar.left, moreOrLessEquals(edge, epsilon: 0.5));
    expect(line.left, moreOrLessEquals(edge, epsilon: 0.5));
  });

  // On the open page Details opens the teacher's note; in the collapsed bar
  // a press anywhere opens the course, so Details is not offered.
  testWidgets('shows no Details for a Can-Do that has a note', (tester) async {
    final room = stubTwoMissionCourse();
    putCopy(
      room,
      {'lo-1': [], 'lo-2': []},
      revision: 2,
      notes: {'lo-1': 'Lesson 6', 'lo-2': 'Lesson 7'},
    );
    await pumpBar(tester);

    final card = find.byType(MissionCard);
    expect(card, findsOneWidget);
    final pacing = tester.widget<MissionCard>(card).group.pacing;
    expect(pacing?.note, isNotEmpty, reason: 'the Can-Do on show has a note');
    expect(tester.widget<MissionCard>(card).showNoteToggle, isFalse);
    expect(find.text('Details'), findsNothing);
    expect(
      find.descendant(of: card, matching: find.byType(TextButton)),
      findsNothing,
    );
    expect(find.textContaining('Lesson'), findsNothing);
  });

  testWidgets(
    'with Details hidden the dates still close the Can-Do\'s line, at '
    'the bar\'s trailing inset',
    (tester) async {
      final room = stubTwoMissionCourse();
      putCopy(
        room,
        {'lo-1': [], 'lo-2': []},
        revision: 2,
        notes: {'lo-1': 'Lesson 6', 'lo-2': 'Lesson 7'},
        dueAt: {'lo-1': '2027-01-08T22:00:00Z', 'lo-2': '2027-01-15T22:00:00Z'},
      );
      await pumpBar(tester);
      expect(tester.takeException(), isNull);

      expect(find.text('Details'), findsNothing);
      final bar = tester.getRect(find.byType(CourseContextBar));
      final dates = tester.getRect(find.byType(MissionDueChip));
      final statement = tester.getRect(
        find.descendant(
          of: find.byType(MissionCard),
          matching: find.byType(TranslatingTitle),
        ),
      );
      expect(
        statement.left,
        moreOrLessEquals(
          bar.left + SpaceDetailsContent.contentPadding.start,
          epsilon: 0.5,
        ),
      );
      expect(dates.left, greaterThanOrEqualTo(statement.right));
      expect(
        dates.right,
        moreOrLessEquals(
          bar.right - SpaceDetailsContent.contentPadding.end,
          epsilon: 0.5,
        ),
      );
      expect(dates.center.dy, closeTo(statement.center.dy, 4.0));
    },
  );

  testWidgets('a press on the Can-Do\'s line or bar opens the course, as '
      'anywhere on the bar', (tester) async {
    stubTwoMissionCourse();
    await pumpBar(tester);

    await tester.tap(find.byType(MissionXpBar));
    await tester.pumpAndSettle();
    expect(find.byType(MissionXpKindsCard), findsNothing);
    final uri = router.routerDelegate.currentConfiguration.uri;
    expect(
      parseOpenPanels(uri).left.any((t) => t.type == PanelTypesEnum.course),
      isTrue,
    );
  });

  testWidgets('at large text the Can-Do\'s line still fits inside the bar', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    stubTwoMissionCourse();
    await pumpBar(tester);
    expect(tester.takeException(), isNull);

    final bar = tester.getRect(find.byType(CourseContextBar));
    expect(
      tester.getRect(find.byType(MissionXpBar)).bottom,
      lessThanOrEqualTo(bar.bottom),
    );
  });

  testWidgets('docked above an activity plan it drops the actions', (
    tester,
  ) async {
    await pumpBar(tester, showActions: false);

    expect(find.byType(CourseHeaderActions), findsNothing);
    expect(find.byType(ChevronToggle), findsOneWidget);
  });

  testWidgets('the chevron is its one announced control, saying collapsed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpBar(tester);

    // The bar is a named GROUP. It used to be one big button holding its own
    // share action and star track, and a screen reader walked straight past
    // the container to those children — leaving the expand affordance
    // reachable by pointer only.
    final bar = tester.getSemantics(find.byType(CourseContextBar));
    expect(bar.flagsCollection.isButton, isFalse);
    expect(bar.label, contains(courseName));

    // The chevron is the control, carrying the state the open card's chevron
    // carries expanded, so one control reads the same way in both states.
    final chevron = tester.getSemantics(
      find.descendant(
        of: find.byType(ChevronToggle),
        matching: find.byType(IconButton),
      ),
    );
    expect(chevron.flagsCollection.isButton, isTrue);
    expect(chevron.flagsCollection.isExpanded, Tristate.isFalse);
    expect(chevron.id, isNot(bar.id), reason: 'a stop of its own');

    // The whole-surface tap stays for pointers: it announces nothing and
    // takes no focus, so it is no invisible dead stop for a keyboard user.
    final surface = tester.widget<InkWell>(
      find
          .descendant(
            of: find.byType(CourseContextBar),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(surface.excludeFromSemantics, isTrue);
    expect(surface.canRequestFocus, isFalse);
    semantics.dispose();
  });

  /// Content Studio — a teacher's publish reaches the bar while it is open:
  /// the course's own copy drops a Mission, and the bar's star total follows
  /// on the revision change, without a remount.
  testWidgets('a published copy updates the progress total', (tester) async {
    final room = stubTwoMissionCourse();
    putCopy(room, {
      'lo-1': ['a1'],
      'lo-2': ['b1'],
    });

    await pumpBar(tester);
    int total() => tester
        .widget<ObjectiveStarRow>(find.byType(ObjectiveStarRow))
        .items
        .length;
    expect(total(), 2, reason: 'one star per Mission in the copy');

    await tester.runAsync(() async {
      putCopy(room, {
        'lo-2': ['b1'],
      }, revision: 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(total(), 1, reason: 'the copy dropped lo-1');
  });
}
