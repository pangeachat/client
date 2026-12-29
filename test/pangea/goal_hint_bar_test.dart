import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/filling_goal_diamond.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_hint_bar.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';

/// #10084: the hint on the current goal, the lightbulb that opens it, and
/// the diamond's pulse when the goal is earned.
void main() {
  group('the lightbulb before there is text', () {
    AssistanceStateEnum? state({
      bool empty = true,
      bool subscribed = true,
      bool hasHint = false,
      bool hasSuggestion = false,
    }) => idleAssistanceState(
      empty: empty,
      subscribed: subscribed,
      hasHint: hasHint,
      hasSuggestion: hasSuggestion,
    );

    test('a hint shows to a learner with no subscription', () {
      expect(
        state(subscribed: false, hasHint: true),
        AssistanceStateEnum.hinting,
      );
    });

    test('a hint comes before a suggestion, so it can be reopened', () {
      expect(
        state(hasHint: true, hasSuggestion: true),
        AssistanceStateEnum.hinting,
      );
      expect(state(hasSuggestion: true), AssistanceStateEnum.suggesting);
    });

    test('typing puts the hint state away', () {
      expect(state(empty: false, hasHint: true), isNull);
      expect(
        state(empty: false, subscribed: false, hasHint: true),
        AssistanceStateEnum.noSub,
      );
    });

    test('with nothing waiting, the button is its usual self', () {
      expect(state(), AssistanceStateEnum.noMessage);
      expect(state(subscribed: false), AssistanceStateEnum.noSub);
    });
  });

  test('a hint is read from a goal with a bar, and cleared otherwise', () {
    const hint = 'Say why.';
    expect(
      OrchestratorController.hintOf(
        const GoalProgress(done: 0, total: 100, hint: hint),
      ),
      hint,
    );
    expect(
      OrchestratorController.hintOf(
        const GoalProgress(done: 1, total: 1, hint: hint),
      ),
      '',
    );
    expect(OrchestratorController.hintOf(null), '');
  });

  test('a hint opens only for the goal the header shows', () {
    bool shows(String hint, String? shown, String? current) =>
        OrchestratorController.hintShows(
          hint: hint,
          shownGoalId: shown,
          currentGoalId: current,
        );

    expect(shows('Say why.', 'g2', 'g2'), isTrue);
    // Goal 1 is still being celebrated in the header: goal 2's hint waits.
    expect(shows('Say why.', 'g1', 'g2'), isFalse);
    // The plan has not loaded, so the header shows no goal yet.
    expect(shows('Say why.', null, 'g2'), isFalse);
    expect(shows('', 'g2', 'g2'), isFalse);
  });

  group('the hint strip', () {
    Future<void> pump(
      WidgetTester tester,
      ValueNotifier<bool> open,
      ValueNotifier<String> hint,
    ) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: GoalHintBar(open: open, hint: hint),
        ),
      ),
    );

    testWidgets('opens, is put away by its button, and reopens', (
      tester,
    ) async {
      final open = ValueNotifier(false);
      final hint = ValueNotifier('Add your role.');
      addTearDown(open.dispose);
      addTearDown(hint.dispose);
      await pump(tester, open, hint);
      await tester.pumpAndSettle();

      final strip = find.byType(SizeTransition);
      expect(tester.getSize(strip).height, 0);
      // Put away, its button is not there for a screen reader.
      expect(find.bySemanticsLabel('Close'), findsNothing);

      open.value = true;
      await tester.pumpAndSettle();
      expect(tester.getSize(strip).height, greaterThan(0));
      expect(find.textContaining('Add your role.'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(open.value, isFalse);
      expect(tester.getSize(strip).height, 0);

      // As the lightbulb does.
      open.value = true;
      await tester.pumpAndSettle();
      expect(tester.getSize(strip).height, greaterThan(0));
    });

    testWidgets('a long hint is shown whole, never cut short', (tester) async {
      final open = ValueNotifier(true);
      final hint = ValueNotifier(
        List.filled(12, 'Say which day and time suits you.').join(' '),
      );
      addTearDown(open.dispose);
      addTearDown(hint.dispose);
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pump(tester, open, hint);
      await tester.pumpAndSettle();

      final text = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('goal-hint-text')),
          matching: find.byType(RichText),
        ),
      );
      expect(text.maxLines, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a very long hint scrolls inside the strip, which takes no '
        'more than a third of the screen', (tester) async {
      final open = ValueNotifier(true);
      final hint = ValueNotifier(
        List.filled(60, 'Say which day and time suits you.').join(' '),
      );
      addTearDown(open.dispose);
      addTearDown(hint.dispose);
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pump(tester, open, hint);
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byType(SizeTransition)).height,
        lessThan(480 / 3),
      );

      // With the keyboard up, the third is of what is left above it.
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(SizeTransition)).height,
        lessThan(240 / 3 + 10),
      );
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('goal-hint-text')),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new hint replaces the text, and is announced', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final open = ValueNotifier(true);
      final hint = ValueNotifier('Add your role.');
      addTearDown(open.dispose);
      addTearDown(hint.dispose);
      await pump(tester, open, hint);
      await tester.pumpAndSettle();

      hint.value = 'Say it as a full sentence.';
      await tester.pumpAndSettle();
      final text = find.byKey(const ValueKey('goal-hint-text'));
      expect(
        find.descendant(
          of: text,
          matching: find.textContaining('full sentence', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(text),
        matchesSemantics(
          label: 'Hint: Say it as a full sentence.',
          isLiveRegion: true,
        ),
      );
      handle.dispose();
    });
  });

  group('the diamond', () {
    Future<void> pump(WidgetTester tester, {required bool earned}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: FillingGoalDiamond(earned: earned, fill: 0.4, size: 28),
            ),
          ),
        );

    double scale(WidgetTester tester) => tester
        .widget<ScaleTransition>(
          find.descendant(
            of: find.byType(FillingGoalDiamond),
            matching: find.byType(ScaleTransition),
          ),
        )
        .scale
        .value;

    testWidgets('pulses once when the goal is earned, after it fills', (
      tester,
    ) async {
      await pump(tester, earned: false);
      await tester.pumpAndSettle();
      await pump(tester, earned: true);

      // Still while the gold rises.
      await tester.pump(FillingGoalDiamond.rise ~/ 2);
      expect(scale(tester), 1.0);

      await tester.pump(FillingGoalDiamond.rise);
      await tester.pump(FillingGoalDiamond.pulse ~/ 4);
      expect(scale(tester), greaterThan(1.0));

      await tester.pumpAndSettle();
      expect(scale(tester), 1.0);
    });

    testWidgets('does not pulse when first shown already earned', (
      tester,
    ) async {
      await pump(tester, earned: true);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        expect(scale(tester), 1.0);
      }
    });
  });
}
