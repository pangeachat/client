import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/dotted_border_painter.dart';

/// The back of a face-down emoji card on a word card that would give a
/// practice answer away: a tinted square with a dotted outline and a question
/// mark, the blank the message toolbar's practice draws (Will, 2026-12-12).
/// It replaces a blur, whose colours still hinted at the emoji under it.
class HiddenAnswerBox extends StatelessWidget {
  /// The side of the square, the size of what it hides.
  final double size;

  const HiddenAnswerBox({required this.size, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(AppConfig.borderRadius / 2);
    return CustomPaint(
      foregroundPainter: DottedBorderPainter(
        color: theme.colorScheme.onSurfaceVariant.withAlpha(160),
        borderRadius: radius,
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: theme.colorScheme.onSurfaceVariant.withAlpha(24),
          borderRadius: radius,
        ),
        child: Center(
          child: Text(
            '?',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
