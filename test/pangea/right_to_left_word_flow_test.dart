import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/right_to_left_word_flow.dart';

void main() {
  Widget box(String key, double width) =>
      SizedBox(key: ValueKey(key), width: width, height: 20);

  Future<void> pump(WidgetTester tester, List<List<Widget>> words) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 220,
              child: RightToLeftWordFlow(
                lines: [words],
                spaceWidth: 4,
                lineHeight: 20,
              ),
            ),
          ),
        ),
      );

  Rect rect(WidgetTester tester, String key) =>
      tester.getRect(find.byKey(ValueKey(key)));

  testWidgets('the pieces of a word sit side by side from the right', (
    tester,
  ) async {
    await pump(tester, [
      [box('a', 50), box('b', 20)],
      [box('c', 50)],
    ]);
    expect(rect(tester, 'a').top, rect(tester, 'c').top);
    expect(rect(tester, 'b').right, rect(tester, 'a').left);
    expect(rect(tester, 'c').right, rect(tester, 'b').left - 4);
  });

  testWidgets('a word wider than the line wraps inside it, and the next word '
      'starts below it', (tester) async {
    await pump(tester, [
      [box('a', 100), box('b', 100), box('c', 100)],
      [box('d', 50)],
    ]);
    expect(tester.takeException(), isNull);
    expect(rect(tester, 'a').right, 220);
    expect(rect(tester, 'b').right, rect(tester, 'a').left);
    expect(rect(tester, 'c').top, rect(tester, 'a').bottom);
    expect(rect(tester, 'c').right, 220);
    // Not beside the word's first line, which would be out of reading order.
    expect(
      rect(tester, 'd').top,
      greaterThanOrEqualTo(rect(tester, 'c').bottom),
    );
    expect(rect(tester, 'd').right, 220);
  });
}
