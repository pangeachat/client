import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_start_goals.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_diamond_row.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #9929 — the start page's goals sit with its buttons: closed, the diamonds
/// and the next goal; a tap opens the whole list in their place.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const goals = [
    ActivityRoleGoal(id: 'g1', description: 'Greet each other'),
    ActivityRoleGoal(id: 'g2', description: 'Suggest a day'),
    ActivityRoleGoal(id: 'g3', description: 'Agree on a plan'),
  ];

  setUpAll(() {
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() {
    MatrixState.pAnyState = PangeaAnyState();
  });

  Future<L10n> pump(WidgetTester tester, {bool showGoalXp = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActivityStartGoals(
                goals: goals,
                completedGoalIds: const {'g1'},
                showGoalXp: showGoalXp,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(Scaffold)));
  }

  testWidgets('closed, it shows the diamonds and the next unearned goal', (
    tester,
  ) async {
    await pump(tester);

    expect(find.byType(GoalStatusWidget), findsNWidgets(3));
    expect(find.text('Suggest a day'), findsOneWidget);
    expect(find.text('Greet each other'), findsNothing);
    expect(find.byType(ActivityDropdownContent), findsNothing);
  });

  testWidgets('a tap opens every goal, and another closes it', (tester) async {
    await pump(tester);

    await tester.tap(find.byType(GoalDiamondRow));
    await tester.pumpAndSettle();
    for (final goal in goals) {
      expect(find.text(goal.description), findsOneWidget);
    }

    await tester.tap(find.byType(GoalDiamondRow));
    await tester.pumpAndSettle();
    expect(find.text('Greet each other'), findsNothing);
  });

  testWidgets('what a goal pays shows only where its XP counts', (
    tester,
  ) async {
    final l10n = await pump(tester);
    expect(find.text(l10n.goalXpEach(50)), findsOneWidget);

    await pump(tester, showGoalXp: false);
    expect(find.text(l10n.goalXpEach(50)), findsNothing);
  });
}
