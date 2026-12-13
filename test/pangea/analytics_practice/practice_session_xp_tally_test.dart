import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp_tally.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';

/// The practice header's running XP is drawn as an activity session's goal
/// header draws its own, and a session that has lost XP reads as a loss.
void main() {
  Future<void> pump(WidgetTester tester, int xp) => tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: PracticeSessionXpTally(xp: xp)),
    ),
  );

  testWidgets('the tally is the activity header XP, gains and losses', (
    tester,
  ) async {
    await pump(tester, 17);
    await tester.pumpAndSettle();
    expect(find.byType(GoalXpText), findsOneWidget);
    expect(find.text('17 XP'), findsOneWidget);

    await pump(tester, -3);
    await tester.pumpAndSettle();
    expect(find.text('-3 XP'), findsOneWidget);
  });
}
