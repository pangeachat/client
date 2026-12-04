import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_list.dart';
import 'activity_session_fixtures.dart';

void main() {
  Future<void> pumpAtWidth(WidgetTester tester, double width) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: ActivityParticipantList(
                activity: twoRoleActivityPlan(),
                assignedRoles: const {},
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
}
