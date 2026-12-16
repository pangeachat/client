import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_band.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_title.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_jump_button.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_session_fixtures.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #9929 — a live session's goal header lives in the chat's app bar: the
/// diamonds in the title row beside the media button, and under them a band
/// with the current goal. Either opens the goal list.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = testSessionUserId;
  const partner = '@partner:fakeServer.notExisting';

  late Client client;
  late List<bool> toggles;

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:fakeServer.notExisting');
    final tempDir = await Directory.systemTemp.createTemp('goal_band');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    MatrixState.pAnyState = PangeaAnyState();
    toggles = [];
  });

  tearDown(() async {
    await client.dispose();
  });

  Room roleplay({Map<String, List<String>> awarded = const {}}) {
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(id: 'r1', userId: me, role: 'Fan'),
        'r2': ActivityRoleModel(id: 'r2', userId: partner, role: 'V'),
      },
      awarded: awarded,
    );
    room.setState(
      activitySessionStateEvent(
        room,
        type: EventTypes.RoomPowerLevels,
        content: {
          'users': {me: 50},
          'users_default': 0,
          'events': {
            PangeaEventTypes.activityRole: 0,
            PangeaEventTypes.activitySummary: 0,
          },
        },
      ),
    );
    return room;
  }

  Future<L10n> pumpHeader(
    WidgetTester tester,
    Room room, {
    double width = 390.0,
    ActivityRoleGoal? active,
    bool callSaving = false,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(width, 900.0);
    addTearDown(tester.view.reset);
    final open = ValueNotifier(false);
    final activeGoal = ValueNotifier<ActivityRoleGoal?>(active);
    final expanded = ValueNotifier(false);
    void setOpen(bool value) {
      toggles.add(value);
      open.value = value;
    }

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 48.0,
                  child: ActivityGoalTitle(
                    room: room,
                    activeGoalNotifier: activeGoal,
                    visibilityNotifier: open,
                    setShowDropdown: setOpen,
                    onJumpToMedia: () {},
                  ),
                ),
                ListenableBuilder(
                  listenable: expanded,
                  builder: (context, _) => ActivityGoalBand(
                    room: room,
                    activeGoalNotifier: activeGoal,
                    visibilityNotifier: open,
                    setShowDropdown: setOpen,
                    expandedNotifier: expanded,
                    callSaving: callSaving,
                    height: ActivityGoalBand.heightFor(
                      context,
                      room: room,
                      activeGoal: active,
                      callSaving: callSaving,
                      width: width,
                      expanded: expanded.value,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // The media thumbnail's loading shimmer never settles.
    await tester.pump(const Duration(milliseconds: 600));
    return L10n.of(tester.element(find.byType(Scaffold)));
  }

  testWidgets('the diamonds sit in the title row and the current goal in the '
      'band; either opens the list', (tester) async {
    final l10n = await pumpHeader(tester, roleplay());

    expect(
      find.descendant(
        of: find.byType(ActivityGoalTitle),
        matching: find.byType(GoalStatusWidget),
      ),
      findsNWidgets(3),
    );
    expect(
      find.descendant(
        of: find.byType(ActivityGoalBand),
        matching: find.text('goal 1'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('goal 1'));
    // The media thumbnail's loading shimmer never settles.
    await tester.pump(const Duration(milliseconds: 600));
    expect(toggles, [true]);
    expect(find.text(l10n.goals), findsOneWidget);

    await tester.tap(find.byType(GoalStatusWidget).first);
    // The media thumbnail's loading shimmer never settles.
    await tester.pump(const Duration(milliseconds: 600));
    expect(toggles, [true, false]);
  });

  group('goal progress in the diamonds (#10084)', () {
    Room withProgress(Map<String, dynamic> progress) {
      final room = roleplay();
      room.setState(
        activitySessionStateEvent(
          room,
          type: PangeaEventTypes.orchestratorAwardedGoals,
          content: {
            'awards': <String, dynamic>{},
            'progress': {'r1': progress},
          },
        ),
      );
      return room;
    }

    List<double> fills(WidgetTester tester) => tester
        .widgetList<GoalStatusWidget>(find.byType(GoalStatusWidget))
        .map((w) => w.fill)
        .toList();

    testWidgets("fills the current goal's diamond by the share done", (
      tester,
    ) async {
      await pumpHeader(
        tester,
        withProgress({
          'slug-1': {'done': 40, 'total': 100},
        }),
      );

      expect(fills(tester).first, 0.4);
      expect(fills(tester).skip(1), everyElement(0.0));
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('fills by area, so a small share still shows', (tester) async {
      // 12% of the area reaches about a quarter of the way up.
      expect(GoalDiamond.levelFor(0.12), closeTo(0.245, 0.001));
      expect(GoalDiamond.levelFor(0.5), 0.5);
      expect(GoalDiamond.levelFor(1), 1.0);
    });

    testWidgets(
      'shows the hint under the current goal, and makes room for it',
      (tester) async {
        final hint = find.byKey(const ValueKey('goal-progress-hint'));
        await pumpHeader(tester, roleplay());
        final plain = tester.getSize(find.byType(ActivityGoalBand)).height;
        expect(hint, findsNothing);

        await pumpHeader(
          tester,
          withProgress({
            'slug-1': {'done': 1, 'total': 3, 'hint': 'Say why you like it.'},
          }),
        );
        expect(find.text('Say why you like it.'), findsOneWidget);
        expect(
          tester.getSize(find.byType(ActivityGoalBand)).height,
          greaterThan(plain),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('leaves the diamond empty with no progress recorded', (
      tester,
    ) async {
      await pumpHeader(tester, roleplay());

      expect(fills(tester), everyElement(0.0));
    });

    testWidgets('leaves the diamond empty for a goal earned in one step', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        withProgress({
          'slug-1': {'done': 0, 'total': 1},
        }),
      );

      expect(fills(tester), everyElement(0.0));
    });

    testWidgets('shows no hint for a goal that is not the current one', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        withProgress({
          'slug-2': {'done': 1, 'total': 3, 'hint': 'Add a reason.'},
        }),
      );

      expect(find.text('Add a reason.'), findsNothing);
      expect(fills(tester)[1], closeTo(1 / 3, 0.001));
    });
  });

  testWidgets('with every goal earned the band says to tap when done, and '
      'holds no button of its own', (tester) async {
    final l10n = await pumpHeader(
      tester,
      roleplay(
        awarded: {
          'r1': ['g1', 'g2', 'g3'],
        },
      ),
      // Wide enough for the line in the test font, which a narrower band
      // would cut with Show more.
      width: 1400.0,
    );

    expect(find.text(l10n.allGoalsCompletedHint), findsOneWidget);
    expect(find.text(l10n.completeActivityButton), findsNothing);
  });

  testWidgets('the media button is the picture alone', (tester) async {
    final l10n = await pumpHeader(tester, roleplay());
    expect(find.byTooltip(l10n.jumpToActivityMedia), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ActivityMediaJumpButton),
        matching: find.byType(Text),
      ),
      findsNothing,
    );
  });

  testWidgets('the current goal sits in the exact middle of the band, clear '
      'of the session XP at its end', (tester) async {
    await pumpHeader(tester, roleplay());
    final band = tester.getRect(find.byType(ActivityGoalBand));
    final goal = tester.getRect(find.text('goal 1'));
    expect(goal.center.dx, moreOrLessEquals(band.center.dx, epsilon: 0.5));
    expect(find.byIcon(Icons.expand_more), findsNothing);
  });

  testWidgets('a long goal is cut with Show more, which opens it in place', (
    tester,
  ) async {
    final l10n = await pumpHeader(
      tester,
      roleplay(),
      width: 360.0,
      active: ActivityRoleGoal(
        id: 'g1',
        goalSlug: 'slug-1',
        description: List.filled(40, 'a long goal').join(' '),
      ),
    );
    expect(find.text(l10n.showMore), findsOneWidget);
    final closed = tester.getSize(find.byType(ActivityGoalBand)).height;

    await tester.tap(find.text(l10n.showMore));
    await tester.pump(const Duration(milliseconds: 600));
    expect(toggles, isEmpty);
    expect(find.text(l10n.showLess), findsOneWidget);
    expect(
      tester.getSize(find.byType(ActivityGoalBand)).height,
      greaterThan(closed),
    );
  });

  testWidgets('the header controls are named buttons', (tester) async {
    final handle = tester.ensureSemantics();
    final l10n = await pumpHeader(tester, roleplay());
    expect(find.bySemanticsLabel(l10n.jumpToActivityMedia), findsOneWidget);
    final goals = tester.getSemantics(
      find.descendant(
        of: find.byType(ActivityGoalTitle),
        matching: find.bySemanticsLabel(l10n.goals),
      ),
    );
    expect(goals.flagsCollection.isButton, isTrue);
    handle.dispose();
  });

  testWidgets('an opened long goal is capped and scrolls rather than growing '
      'past its share of the screen', (tester) async {
    final l10n = await pumpHeader(tester, roleplay(), width: 360.0);
    final context = tester.element(find.byType(ActivityGoalBand));
    final goal = ActivityRoleGoal(
      id: 'g1',
      goalSlug: 'slug-1',
      description: List.filled(200, 'a long goal').join(' '),
    );
    double height({required bool expanded, double cap = double.infinity}) =>
        ActivityGoalBand.heightFor(
          context,
          room: roleplay(),
          activeGoal: goal,
          callSaving: false,
          width: 360.0,
          expanded: expanded,
          maxHeight: cap,
        );
    expect(height(expanded: true), greaterThan(200.0));
    expect(height(expanded: true, cap: 200.0), 200.0);
    // The cap only bounds an opened goal.
    expect(height(expanded: false, cap: 10.0), height(expanded: false));
    expect(l10n, isNotNull);
  });

  testWidgets('quick taps leave the goal centred', (tester) async {
    await pumpHeader(tester, roleplay());
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byType(ActivityGoalBand));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    final band = tester.getRect(find.byType(ActivityGoalBand));
    final goal = tester.getRect(find.text('goal 1'));
    expect(goal.center.dx, moreOrLessEquals(band.center.dx, epsilon: 0.5));
  });

  // A session played by call (Hard), once its call has ended and is being
  // saved: the band says so in place of the current goal, and is sized for
  // that text. Any other session ignores the saving state.
  testWidgets('while a Hard call is being saved the band says so', (
    tester,
  ) async {
    final room = roleplay();
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityPlan,
        content: {
          ...twoRoleActivityPlan(activityId: testSessionActivityId).toJson(),
          ActivitySessionConstants.playLevel: 'hard',
        },
      ),
    );
    final l10n = await pumpHeader(tester, room, callSaving: true);
    // Long text is cut with "Show more", as a long goal is.
    final saving = l10n.activityCallSaving.split(' ').take(3).join(' ');
    expect(find.textContaining(saving), findsOneWidget);
    expect(find.text('goal 1'), findsNothing);
    expect(tester.takeException(), isNull);

    await pumpHeader(tester, roleplay(), callSaving: true);
    expect(find.textContaining(saving), findsNothing);
    expect(find.text('goal 1'), findsOneWidget);
  });
}
