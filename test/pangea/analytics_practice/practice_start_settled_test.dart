import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_settled.dart';

/// Will, 2026-12-30: the start page's emojis change once the learner pauses.
void main() {
  testWidgets('the row waits for the choices to pause, then changes once', (
    tester,
  ) async {
    final shown = <String>[];
    Future<void> pump(List<String> items) => tester.pumpWidget(
      MaterialApp(
        home: PracticeStartSettled<String>(
          items: items,
          builder: (items) {
            final text = items.join();
            if (shown.isEmpty || shown.last != text) shown.add(text);
            return Text(text);
          },
        ),
      ),
    );

    await pump(['a']);
    for (final items in [
      ['a', 'b'],
      ['a', 'b', 'c'],
      ['a', 'b', 'c', 'd'],
    ]) {
      await pump(items);
      await tester.pump(PracticeStartSettled.pause ~/ 2);
    }
    expect(shown, ['a']);

    await tester.pump(PracticeStartSettled.pause);
    expect(shown, ['a', 'abcd']);
  });

  testWidgets('closing the page while it waits is safe', (tester) async {
    Widget row(List<String> items) => MaterialApp(
      home: PracticeStartSettled<String>(
        items: items,
        builder: (items) => Text(items.join()),
      ),
    );
    await tester.pumpWidget(row(['a']));
    await tester.pumpWidget(row(['b']));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(PracticeStartSettled.pause);
    expect(tester.takeException(), isNull);
  });
}
