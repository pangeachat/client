import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// "Translating…" with a small spinner: the text above it is still the
/// original and its translation is on its way.
class TranslatingLabel extends StatelessWidget {
  /// Null takes the theme's small label size.
  final double? fontSize;

  /// Whether a screen reader announces it as it appears. Off by default: a
  /// course shows one on every card.
  final bool announced;

  const TranslatingLabel({this.fontSize, this.announced = false, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall?.copyWith(
      color: color,
      fontSize: fontSize,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4.0,
      children: [
        SizedBox.square(
          dimension: style?.fontSize,
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            strokeAlign: BorderSide.strokeAlignInside,
            color: color,
          ),
        ),
        Flexible(
          child: Semantics(
            // Its own node, apart from the title it stands under.
            container: announced,
            liveRegion: announced,
            child: Text(
              L10n.of(context).translatingLabel,
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }
}
