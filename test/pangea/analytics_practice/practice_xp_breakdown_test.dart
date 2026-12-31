import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_xp_breakdown.dart';
import '../sync_l10n.dart';

/// The finished session's page lists where its XP came from and counts it up.
void main() {
  late List<LocalizationsDelegate<dynamic>> l10n;
  setUpAll(() async => l10n = await SyncL10n.delegates());

  const earned = PracticeSessionXp(
    right: {
      ConstructUseTypeEnum.corLA: (count: 2, xp: 10),
      ConstructUseTypeEnum.corLM: (count: 6, xp: 30),
    },
    wrongAnswers: (count: 3, xp: -3),
    hints: (count: 4, xp: -4),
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
    expect(find.text('Correct meanings × 6'), findsOneWidget);
    expect(find.text('+ 30'), findsOneWidget);
    expect(find.text('30 of 56 XP'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('Correct listening × 2'), findsOneWidget);
    expect(find.text('+ 10'), findsOneWidget);
    expect(find.text('Wrong answers × 3'), findsOneWidget);
    expect(find.text('Hints × 4'), findsOneWidget);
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
          right: {ConstructUseTypeEnum.corLM: (count: 2, xp: 10)},
          wrongAnswers: (count: 0, xp: 0),
          hints: (count: 0, xp: 0),
          accuracyBonus: 2,
          speedBonus: 2,
          possible: 14,
        ),
        still: true,
      ),
    );
    await tester.pump();
    expect(find.textContaining('Wrong answers'), findsNothing);
    expect(find.textContaining('Hints'), findsNothing);
    expect(find.text('14 of 14 XP'), findsOneWidget);
  });

  testWidgets('a kind with no line of its own still adds up to the total', (
    tester,
  ) async {
    await tester.pumpWidget(
      page(
        const PracticeSessionXp(
          right: {
            ConstructUseTypeEnum.corLM: (count: 1, xp: 5),
            ConstructUseTypeEnum.corPA: (count: 2, xp: 10),
          },
          wrongAnswers: (count: 0, xp: 0),
          hints: (count: 0, xp: 0),
          accuracyBonus: 0,
          speedBonus: 0,
          possible: 21,
        ),
        still: true,
      ),
    );
    await tester.pump();
    expect(find.text('Right answers × 2'), findsOneWidget);
    expect(find.text('15 of 21 XP'), findsOneWidget);
  });

  testWidgets('shows no figure when measuring failed', (tester) async {
    await tester.pumpWidget(page(null));
    await tester.pumpAndSettle();
    expect(find.textContaining('XP'), findsNothing);
    expect(find.text('Accuracy: 75%'), findsOneWidget);
  });
}
