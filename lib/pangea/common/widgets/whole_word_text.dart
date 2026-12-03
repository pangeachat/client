import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Centred text that wraps between its words and never inside one. It grows
/// with the device text size until its longest word fills the width, then
/// stops; a plain [Text] would go on to split that word across two lines.
class WholeWordText extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const WholeWordText(this.text, {this.style, super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            // Without a space in it, text such as a Chinese headline would be
            // measured as one long word.
            text: ' $text',
            // Resolved the way Text resolves it.
            style: DefaultTextStyle.of(context).style
                .merge(style)
                .copyWith(
                  fontWeight: MediaQuery.boldTextOf(context)
                      ? FontWeight.bold
                      : null,
                  letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(
                    context,
                  ),
                ),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final longestWord = painter.minIntrinsicWidth.ceilToDouble();
        painter.dispose();

        return FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(longestWord, constraints.maxWidth),
            ),
            child: Text(text, textAlign: TextAlign.center, style: style),
          ),
        );
      },
    );
  }
}
