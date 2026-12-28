import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_list.dart';
import 'package:fluffychat/widgets/activity_star_row.dart';
import 'activity_session_fixtures.dart';

void main() {
  Future<void> pumpAtWidth(
    WidgetTester tester,
    double width, {
    bool nameUnderAvatar = false,
    bool goals = false,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: ActivityParticipantList(
                activity: twoRoleActivityPlan(),
                assignedRoles: const {},
                nameUnderAvatar: nameUnderAvatar,
                showStarsCard: (_) => goals,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('draws its roles, and nothing when a tiny window leaves no '
      'width (#9972)', (tester) async {
    await pumpAtWidth(tester, 400);
    expect(find.byType(ActivityParticipantIndicator), findsNWidgets(2));

    await pumpAtWidth(tester, 0);
    expect(tester.takeException(), isNull);
    expect(find.byType(ActivityParticipantIndicator), findsNothing);
  });

  testWidgets('the start page card puts the role name under the avatar, and '
      'goals only when asked', (tester) async {
    await pumpAtWidth(tester, 400, nameUnderAvatar: true);
    final avatar = find.byType(CircleAvatar).first;
    expect(
      tester.getTopLeft(find.text('Fan')).dy,
      greaterThan(tester.getBottomLeft(avatar).dy),
    );
    expect(find.byType(ActivityStarRow), findsNothing);

    await pumpAtWidth(tester, 400, nameUnderAvatar: true, goals: true);
    expect(find.byType(ActivityStarRow), findsNWidgets(2));
  });

  testWidgets('cards showing goals stay one height when only one role name '
      'wraps', (tester) async {
    // 'Visitor' takes a second line here, 'Fan' does not.
    await pumpAtWidth(
      tester,
      260,
      nameUnderAvatar: true,
      goals: true,
      textScale: 1.4,
    );
    expect(
      tester.getSize(find.text('Visitor')).height,
      greaterThan(tester.getSize(find.text('Fan')).height),
    );
    final cards = find.byType(ActivityParticipantIndicator);
    expect(
      tester.getSize(cards.first).height,
      tester.getSize(cards.last).height,
    );
  });

  testWidgets('at large text the start page cards grow, all to one height', (
    tester,
  ) async {
    final cards = find.byType(ActivityParticipantIndicator);
    for (final width in [260.0, 400.0]) {
      await pumpAtWidth(tester, width, nameUnderAvatar: true, textScale: 2);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(cards.first).height, greaterThan(125));
      expect(
        tester.getSize(cards.first).height,
        tester.getSize(cards.last).height,
      );
    }
  });
}
