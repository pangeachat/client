import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #9318 — a goal clamped to two lines in the goal list can be read in full
/// through an inline "Show more", and a goal that fits offers no control.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Legacy goal lengths run well past the cap on a phone (#7971).
  final longGoal = List.filled(
    9,
    'compare the two countries in detail',
  ).join(' and ');
  const shortGoal = 'Say goodbye';

  setUpAll(() {
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() {
    MatrixState.pAnyState = PangeaAnyState();
  });

  testWidgets('every goal is listed; only a long one gets Show more', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390.0, 900.0);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActivityDropdownContent(
                goals: [
                  ActivityRoleGoal(id: 'g1', description: longGoal),
                  const ActivityRoleGoal(id: 'g2', description: shortGoal),
                ],
                isGoalCompleted: (_) => false,
                activeGoalId: 'g1',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = L10n.of(tester.element(find.byType(Scaffold)));

    expect(find.text(shortGoal), findsOneWidget);
    expect(find.textContaining(l10n.showMore), findsOneWidget);
    expect(find.textContaining(longGoal), findsNothing);

    await tester.tapOnText(find.textRange.ofSubstring(l10n.showMore));
    await tester.pumpAndSettle();
    expect(find.textContaining(longGoal), findsOneWidget);
  });
}
