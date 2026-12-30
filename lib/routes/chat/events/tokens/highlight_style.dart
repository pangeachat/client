import 'package:flutter/material.dart';

import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';

/// A color-parameterized inline highlight [TextStyle]: UNDERLINE ([color] at a
/// shared token decoration thickness when [fill] is false, or BACKFILL
/// ([color] as the background) when [fill] is true.
///
/// [style] draws the underline as something other than a solid rule, so two
/// underlines can be told apart with colour removed (SC 1.4.1) — the STT diff
/// dashes its unchanged runs. Ignored when [fill].
///
/// Extracted VERBATIM from the private `PangeaTextController._underlineStyle`
/// (`pangea_text_controller.dart`) so the IGC input field and the streaming
/// edit-diff view share one primitive. Behaviour-identical mapping:
/// `_underlineStyle(c, isSelected)` == `highlightTextStyle(color: c, fill: isSelected)`.
TextStyle highlightTextStyle({
  required Color color,
  bool fill = false,
  TextDecorationStyle style = TextDecorationStyle.solid,
}) => TextStyle(
  decoration: fill ? null : TextDecoration.underline,
  decorationColor: fill ? null : color,
  decorationStyle: fill ? null : style,
  decorationThickness: fill ? null : tokenUnderlineHeight,
  backgroundColor: fill ? color : null,
);

/// How far a [HighlightBox] reaches past each side of its word. Half a space at
/// the message font size, so the boxes of two words with a space between them
/// meet. Boxes of words written with no space, as in Chinese, overlap by twice
/// this, which shows as a faint darker sliver.
const double highlightOverhang = 2;

/// The rounded backfill box behind `TokenRenderingUtil.vocabHighlight`: [color]
/// at alpha 50 with a 12px radius, drawn [highlightOverhang] past each side of
/// [child].
///
/// The overhang is painted, not laid out, so a highlighted word takes exactly
/// the room of a plain one. Padding would split a word written joined to the
/// token before it, as Arabic "و" is, and could move words to another line
/// when a message's tokens arrive after its text (#10094).
class HighlightBox extends StatelessWidget {
  final Color color;
  final Widget child;

  const HighlightBox({super.key, required this.color, required this.child});

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _HighlightPainter(color.withAlpha(50)),
    child: child,
  );
}

class _HighlightPainter extends CustomPainter {
  final Color color;

  const _HighlightPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromLTRBR(
      -highlightOverhang,
      0,
      size.width + highlightOverhang,
      size.height,
      const Radius.circular(12),
    ),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_HighlightPainter oldDelegate) =>
      oldDelegate.color != color;
}
