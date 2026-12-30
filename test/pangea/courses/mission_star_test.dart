import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// The learner's own star for a Can-Do (#10087): lit from the first star, with
/// their number in a badge from the second.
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

  // The course page's own star, gold once lit.
  final lit = find.byWidgetPredicate(
    (widget) =>
        widget is RoundedMark &&
        widget.shape == RoundedMarkShape.star &&
        widget.fill == PangeaColors.of(Brightness.light).goldFixedDim,
  );

  testWidgets('unlit with no star', (tester) async {
    await pump(tester, const MissionStar(stars: 0, size: 26));
    expect(find.byType(RoundedMark), findsOneWidget);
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
}
