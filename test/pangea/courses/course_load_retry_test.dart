import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/quests/course_reload_requests.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_info_chip_widget.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objectives_view.dart';
import 'package:fluffychat/routes/courses/course_objectives/empty_course_plan_view.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/widgets/layouts/mobile_nav_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../quests/quest_outline_fixtures.dart';
import 'course_missions_fixtures.dart';

/// A course whose Can-Dos failed to load, as with the connection lost, offers
/// Try again, which loads them and has the map and the course's info chips read
/// the course again (#9828).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spaceId = '!course:fakeServer.notExisting';
  late Client client;
  late QuestObjectivesLoader loader;

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.error(Exception('no connection'));
    loader = QuestObjectivesLoader(client: client);
  });

  tearDown(() async {
    loader.dispose();
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    await client.dispose();
  });

  Future<void> pump(WidgetTester tester, Room? room) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: CourseObjectivesList(
            objectivesProvider: loader,
            room: room,
            questId: 'quest-1',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a joined course loads on Try again, and asks the map to', (
    tester,
  ) async {
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(
      room,
      PangeaEventTypes.courseMissions,
      copyContent({
        'lo-1': ['a1'],
        'lo-2': ['b1'],
      }),
    );
    await loader.loadOutline('quest-1', courseRoomId: spaceId);
    expect(loader.questLoader.value, isA<AsyncError>());
    await pump(tester, room);

    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
    final reloads = CourseReloadRequests.notifier.value;
    await tester.tap(find.text('Try again'));
    await tester.idle();

    expect(loader.questLoader.value, isA<AsyncLoaded<QuestOutline>>());
    expect(CourseReloadRequests.notifier.value, reloads + 1);
    await tester.pumpWidget(const SizedBox());
  });

  /// The course's low panel in the app's own bottom sheet, under the course's
  /// title row, with a phone's button sizes.
  Future<void> pumpLowPanel(
    WidgetTester tester,
    Widget panel,
    Size size, {
    double textScale = 1.0,
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    MobileNavWidget.resetHeightMemoryForTest();
    return tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.android,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: MobileNavWidget(
            activeSection: AppSection.courses,
            courseShortcutIcon: const Icon(Icons.add),
            courseShortcutLabel: 'Add a course',
            onCourseShortcutTap: () {},
            onSectionTap: (_) {},
            cavityKey: 'course',
            cavityDefaultsToPeek: true,
            // What the app's shell leaves the sheet at each height.
            maxHeightFraction: size.height < 400 ? 0.41 : 0.8,
            cavityChild: Column(
              children: [
                PanelHeader(
                  leading: IconButton(
                    icon: const Icon(Icons.expand_less),
                    onPressed: () {},
                  ),
                  title: 'Course',
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: SpaceDetailsContent.bodyTopInset,
                    ),
                    child: panel,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  for (final size in const [Size(390, 664), Size(667, 320)]) {
    testWidgets('the low phone panel shows the failure and its retry, then '
        'loads, at $size', (tester) async {
      final room = Room(
        id: spaceId,
        client: client,
        membership: Membership.join,
      );
      client.rooms.add(room);
      putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
      giveCourseItsList(room, {'lo-1': [], 'lo-2': []});
      await loader.loadOutline('quest-1', courseRoomId: spaceId);
      await pumpLowPanel(
        tester,
        CourseCollapsedPeek(room: room, objectivesProvider: loader),
        size,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ErrorIndicator).hitTestable(), findsOneWidget);
      expect(find.text('Try again').hitTestable(), findsOneWidget);

      final answer = Completer<void>();
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
        await answer.future;
        return Result.value(twoCanDoOutline());
      };
      await tester.tap(find.text('Try again'));
      await tester.pump();
      // Loading shows the peek's own pieces, empty, not a spinner.
      expect(find.byType(MissionCardSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);

      answer.complete();
      await tester.idle();
      expect(loader.questLoader.value, isA<AsyncLoaded<QuestOutline>>());
      await tester.pumpWidget(const SizedBox());
    });
  }

  const upright = Size(390, 664);
  const sideways = Size(667, 320);
  for (final (size, textScale, bodyHeight) in [
    (upright, 1.0, 124.0),
    // The panel grows with the Can-Do's name at large text sizes.
    (const Size(320, 568), 2.0, 138.0),
    // The title grows with the text too, which leaves the body less.
    (upright, 3.0, 134.0),
    (sideways, 1.0, 37.0),
  ]) {
    testWidgets('a longer message and its button both show at $size with '
        '${textScale}x text', (tester) async {
      var confirmed = 0;
      await pumpLowPanel(
        tester,
        QuestLoadErrorView(
          CourseListUnreadableException(
            problem: CourseListProblem.missing,
            roomId: spaceId,
            questId: 'quest-1',
            questToConfirm: twoCanDoOutline().quest,
          ),
          compact: true,
          showAddCourse: true,
          onRetry: null,
          onConfirmQuest: (_) => confirmed++,
        ),
        size,
        textScale: textScale,
      );
      await tester.pumpAndSettle();
      final body = tester.getRect(find.byType(QuestLoadErrorView));
      expect(body.height, moreOrLessEquals(bodyHeight, epsilon: 2.0));
      final button = tester.getRect(find.text('Use this course plan'));
      expect(body.contains(button.topLeft), isTrue);
      expect(body.contains(button.bottomRight), isTrue);
      expect(
        tester.getSize(find.byType(SingleChildScrollView).last).height,
        greaterThan(30.0),
        reason: 'the message keeps room for a line',
      );
      final label = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text('Use this course plan'),
          matching: find.byType(RichText),
        ),
      );
      expect(
        label.size.height,
        greaterThanOrEqualTo(label.getMaxIntrinsicHeight(label.size.width)),
        reason: 'the label is not cut off',
      );
      await tester.tap(find.text('Use this course plan').hitTestable());
      expect(confirmed, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final textScale in [1.0, 2.0, 3.0]) {
    testWidgets('a short phone shows the stars alone in the low panel and the '
        'whole page once open, at ${textScale}x text', (tester) async {
      const body = Key('body');
      await pumpLowPanel(
        tester,
        const SizedBox.expand(key: body),
        const Size(360, 470),
        textScale: textScale,
      );
      await tester.pumpAndSettle();
      double bodyHeight() => tester.getSize(find.byKey(body)).height;
      expect(
        bodyHeight(),
        lessThan(SpaceDetailsContent.compactCardMaxHeight),
        reason: 'collapsed',
      );

      await tester.tap(find.byKey(body));
      await tester.pumpAndSettle();
      expect(
        bodyHeight(),
        greaterThanOrEqualTo(SpaceDetailsContent.compactCardMaxHeight),
        reason: 'fully open',
      );
    });
  }

  testWidgets('the low panel says a course has no activities', (tester) async {
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(QuestOutline(quest: twoCanDoOutline().quest, groups: []));
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    await loader.loadOutline('quest-1');
    await pumpLowPanel(
      tester,
      CourseCollapsedPeek(room: room, objectivesProvider: loader),
      const Size(390, 664),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EmptyCoursePlanView), findsOneWidget);
  });

  testWidgets("the course's language and level show after a retry", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: CourseInfoChips('quest-1')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CourseInfoChip), findsNothing);

    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
    CourseReloadRequests.request();
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.language), findsOneWidget);
    expect(find.byIcon(Icons.school), findsOneWidget);
  });

  testWidgets('a preview offers no retry', (tester) async {
    await loader.loadOutline('quest-1');
    await pump(tester, null);

    expect(loader.questLoader.value, isA<AsyncError>());
    expect(find.text('Try again'), findsNothing);
  });
}
