import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/whole_word_text.dart';

void main() {
  testWidgets('grows with the text size until its longest word fills the '
      'width, then stops', (tester) async {
    // The test font's letters are as wide as they are tall, so the 13 letters
    // of "Notifications" fill 195px at 15px each.
    const label = 'Notifications on';
    final expected = {1.0: 10.0, 1.2: 12.0, 1.5: 15.0, 2.0: 15.0, 3.0: 15.0};

    for (final MapEntry(key: textSize, value: letterSize) in expected.entries) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textSize)),
            child: const Scaffold(
              body: SizedBox(
                width: 195.0,
                child: WholeWordText(
                  label,
                  style: TextStyle(fontSize: 10.0, letterSpacing: 0.0),
                ),
              ),
            ),
          ),
        ),
      );

      final text = tester.renderObject<RenderParagraph>(find.text(label));
      final words = text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: label.length),
      );
      final firstLine = MatrixUtils.transformRect(
        text.getTransformTo(null),
        words.first.toRect(),
      );
      expect(
        firstLine.height,
        closeTo(letterSize, 0.1),
        reason: '${textSize}x',
      );
    }
  });
}
