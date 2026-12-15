import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/events/tokens/highlight_style.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';

void main() {
  const c = Color(0xFF123456);

  group('highlightTextStyle', () {
    test('fill: false -> uses the paid-speech underline height', () {
      final s = highlightTextStyle(color: c, fill: false);
      expect(s.decoration, TextDecoration.underline);
      expect(s.decorationColor, c);
      expect(s.decorationThickness, tokenUnderlineHeight);
      expect(s.backgroundColor, isNull);
    });

    test('fill: true -> backfill only (no underline)', () {
      final s = highlightTextStyle(color: c, fill: true);
      expect(s.backgroundColor, c);
      expect(s.decoration, isNull);
      expect(s.decorationColor, isNull);
      expect(s.decorationThickness, isNull);
    });

    test('defaults to underline (fill defaults false)', () {
      expect(highlightTextStyle(color: c).decoration, TextDecoration.underline);
    });
  });

  group('HighlightBox', () {
    testWidgets('paints past the word on each side and takes no room', (
      tester,
    ) async {
      const word = SizedBox(width: 40, height: 20);
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: HighlightBox(color: c, child: word),
          ),
        ),
      );
      expect(tester.getSize(find.byType(HighlightBox)), const Size(40, 20));
      expect(
        tester.renderObject(find.byType(HighlightBox)),
        paints..rrect(
          rrect: RRect.fromLTRBR(-2, 0, 42, 20, const Radius.circular(12)),
          color: c.withAlpha(50),
        ),
      );
    });
  });
}
