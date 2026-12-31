import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_xp_breakdown.dart';
import '../sync_l10n.dart';

/// The finished session's page lists where its XP came from and counts it up.
void main() {
  late List<LocalizationsDelegate<dynamic>> l10n;
  setUpAll(() async => l10n = await SyncL10n.delegates());

  const earned = PracticeSessionXp(
    answers: 40,
    wrongAnswers: -3,
    hints: -4,
    accuracyBonus: 0,
    speedBonus: 8,
    possible: 56,
    missionGain: 20,
  );

  Widget page(
    PracticeSessionXp? xp, {
    bool loading = false,
    bool still = false,
  }) => MaterialApp(
    localizationsDelegates: l10n,
    supportedLocales: L10n.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Scaffold(
        body: PracticeXpBreakdown(
          xp: xp,
          loading: loading,
          accuracy: 75,
          elapsedSeconds: 83,
        ),
      ),
    ),
  );

  testWidgets('counts each source up in turn, then rests on the total', (
    tester,
  ) async {
    await tester.pumpWidget(page(earned));
    await tester.pump();
    expect(find.text('0 of 56 XP'), findsOneWidget);

    // The first line has counted and the later ones have not.
    await tester.pump(PracticeXpBreakdown.perLine);
    expect(find.text('+ 40'), findsOneWidget);
    expect(find.text('40 of 56 XP'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('− 3'), findsOneWidget);
    expect(find.text('− 4'), findsOneWidget);
    expect(find.text('Accuracy: 75%'), findsOneWidget);
    expect(find.text('+ 0'), findsOneWidget);
    expect(find.text('+ 8'), findsOneWidget);
    expect(find.text('41 of 56 XP'), findsOneWidget);
    expect(find.textContaining('+ 20'), findsOneWidget);
  });

  testWidgets('starts counting when the figures arrive', (tester) async {
    await tester.pumpWidget(page(null, loading: true));
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('of 56'), findsNothing);
    await tester.pumpWidget(page(earned));
    await tester.pump();
    expect(find.text('0 of 56 XP'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('41 of 56 XP'), findsOneWidget);
  });

  testWidgets('shows the result at once with reduced motion', (tester) async {
    await tester.pumpWidget(page(earned, still: true));
    await tester.pump();
    expect(find.text('41 of 56 XP'), findsOneWidget);
  });

  testWidgets('leaves out lines that took nothing off', (tester) async {
    await tester.pumpWidget(
      page(
        const PracticeSessionXp(
          answers: 10,
          wrongAnswers: 0,
          hints: 0,
          accuracyBonus: 2,
          speedBonus: 2,
          possible: 14,
        ),
        still: true,
      ),
    );
    await tester.pump();
    expect(find.text('Wrong answers'), findsNothing);
    expect(find.text('Hints'), findsNothing);
    expect(find.text('14 of 14 XP'), findsOneWidget);
  });

  testWidgets('shows no figure when measuring failed', (tester) async {
    await tester.pumpWidget(page(null));
    await tester.pumpAndSettle();
    expect(find.textContaining('XP'), findsNothing);
    expect(find.text('Accuracy: 75%'), findsOneWidget);
  });
}
