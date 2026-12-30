import 'package:flutter_test/flutter_test.dart';

/// Which line each of [words] is drawn on, counted from the top, after
/// checking that the words under [within] read right to left in the order
/// given: no word above the word before it, and each word of a line to the
/// left of the word before it, and each line starting at the same right edge. A paragraph places inline widgets left to
/// right whatever its direction, so a right-to-left sentence whose words are
/// widgets read backwards within each line (#10356).
List<int> rightToLeftWordLines(
  WidgetTester tester,
  List<String> words, {
  required Finder within,
}) {
  final rects = [
    for (final word in words)
      tester.getRect(
        find.descendant(
          of: within,
          matching: find.text(word, findRichText: true),
        ),
      ),
  ];
  final firstRight = rects.first.right;
  final lines = <int>[0];
  for (var i = 1; i < rects.length; i++) {
    final sameLine = rects[i].top < rects[i - 1].bottom;
    if (sameLine) {
      expect(
        rects[i].right,
        lessThanOrEqualTo(rects[i - 1].left),
        reason: '"${words[i]}" is drawn to the left of "${words[i - 1]}"',
      );
      lines.add(lines.last);
    } else {
      expect(
        rects[i].top,
        greaterThanOrEqualTo(rects[i - 1].bottom),
        reason: '"${words[i]}" is on a line below "${words[i - 1]}"',
      );
      expect(
        rects[i].right,
        closeTo(firstRight, 0.01),
        reason: '"${words[i]}" starts its line at the right edge',
      );
      lines.add(lines.last + 1);
    }
  }
  return lines;
}
