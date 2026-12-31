import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_scroll.dart';

void main() {
  Widget page(Object? exercise) => MaterialApp(
    home: PracticeExerciseScroll(
      exercise: exercise,
      child: Column(
        children: [
          Text('word $exercise'),
          const SizedBox(height: 2000.0),
          const Text('last choice'),
        ],
      ),
    ),
  );

  double top(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

  for (final loads in [false, true]) {
    testWidgets('the next exercise opens at its top'
        '${loads ? ' after loading' : ''}', (tester) async {
      await tester.pumpWidget(page('1'));
      await tester.ensureVisible(find.text('last choice'));
      await tester.pump();
      expect(top(tester), greaterThan(0.0));
      if (loads) await tester.pumpWidget(page(null));
      await tester.pumpWidget(page('2'));
      await tester.pump();
      expect(top(tester), 0.0);
    });
  }

  testWidgets('the same exercise keeps its place', (tester) async {
    await tester.pumpWidget(page('1'));
    await tester.ensureVisible(find.text('last choice'));
    await tester.pump();
    final before = top(tester);
    await tester.pumpWidget(page('1'));
    await tester.pump();
    expect(top(tester), before);
  });
}
