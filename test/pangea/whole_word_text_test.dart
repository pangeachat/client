import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/whole_word_text.dart';

void main() {
  /// Pumps [label] at 10px into 195px, and returns where each word of it is
  /// drawn. The test font's letters are as wide as they are tall.
  Future<List<Rect>> pumpWords(
    WidgetTester tester,
    String label, {
    required double textSize,
    double? letterSpacing,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(textSize),
            letterSpacingOverride: letterSpacing,
          ),
          child: Scaffold(
            body: SizedBox(
              width: 195.0,
              child: WholeWordText(
                label,
                style: const TextStyle(fontSize: 10.0, letterSpacing: 0.0),
              ),
            ),
          ),
        ),
      ),
    );
    final text = tester.renderObject<RenderParagraph>(find.text(label));
    return [
      for (final word in RegExp(r'\S+').allMatches(label))
        for (final box in text.getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        ))
          MatrixUtils.transformRect(text.getTransformTo(null), box.toRect()),
    ];
  }

  testWidgets('grows with the text size until its longest word fills the '
      'width, then stops', (tester) async {
    // The 13 letters of "Notifications" fill 195px at 15px each.
    final expected = {1.0: 10.0, 1.2: 12.0, 1.5: 15.0, 2.0: 15.0, 3.0: 15.0};
    for (final MapEntry(key: textSize, value: letterSize) in expected.entries) {
      final words = await pumpWords(
        tester,
        'Notifications on',
        textSize: textSize,
      );
      expect(words, hasLength(2), reason: 'a word is split at ${textSize}x');
      expect(
        words.first.height,
        closeTo(letterSize, 0.1),
        reason: '${textSize}x',
      );
    }
  });

  testWidgets('text that can wrap without spaces does, at its full size', (
    tester,
  ) async {
    // Chinese and Thai are written without spaces. The test font has neither,
    // but hyphens are measured the same way.
    final lines = await pumpWords(tester, 'drop-in-chat-room', textSize: 3.0);
    expect(lines, hasLength(4));
    expect(lines.first.height, closeTo(30.0, 0.1));
  });

  testWidgets('keeps a word whole when the reader widens the letter spacing', (
    tester,
  ) async {
    final words = await pumpWords(
      tester,
      'Notifications on',
      textSize: 1.5,
      letterSpacing: 2.0,
    );
    expect(words, hasLength(2));
  });
}
