import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_star.dart';

/// The learner's own star for a Can-Do (#10087): lit from the first star, with
/// their number in a badge from the second. A Can-Do in a course never shows a
/// number.
void main() {
  Future<void> pump(WidgetTester tester, MissionStar star) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: Center(child: star)),
      ),
    );
    await tester.pumpAndSettle();
  }

  final lit = find.byIcon(Icons.star_rounded);

  testWidgets('unlit with no star', (tester) async {
    await pump(tester, const MissionStar(stars: 0, size: 26));
    expect(lit, findsNothing);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('lit with no number at one star', (tester) async {
    await pump(tester, const MissionStar(stars: 1, size: 26));
    expect(lit, findsOneWidget);
    expect(find.byType(Text), findsNothing);
    expect(find.bySemanticsLabel('Star earned!'), findsOneWidget);
  });

  testWidgets('lit with their number from two', (tester) async {
    await pump(tester, const MissionStar(stars: 2, size: 26));
    expect(lit, findsOneWidget);
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('in a course, complete and never numbered', (tester) async {
    await pump(tester, const MissionStar.inCourse(complete: true, size: 26));
    expect(lit, findsOneWidget);
    expect(find.byType(Text), findsNothing);
    expect(find.bySemanticsLabel('Completed'), findsOneWidget);
  });
}
