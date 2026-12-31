import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pressable_button.dart';

class HintButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool depressed;

  /// Whether a press does anything. A pressed-in button may still act: the
  /// translation hint's second press hides it again.
  final bool enabled;

  /// Whether the hint this button shows and hides is showing, for a button
  /// that stays on screen beside its hint.
  final bool? showing;
  final IconData icon;

  const HintButton({
    required this.onPressed,
    required this.depressed,
    required this.enabled,
    this.showing,
    super.key,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      expanded: showing,
      label: L10n.of(context).goalHint,
      child: PressableButton(
        borderRadius: BorderRadius.circular(20),
        color: theme.toolbarButtonFill,
        onPressed: onPressed,
        depressed: depressed,
        playSound: true,
        colorFactor: 0.3,
        builder: (context, depressed, shadowColor) => Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 40.0,
              width: 40.0,
              decoration: BoxDecoration(
                color: depressed ? shadowColor : theme.toolbarButtonFill,
                shape: BoxShape.circle,
              ),
            ),
            Icon(
              icon,
              size: 20,
              // A darkened fill loses its own ink; the theme's light tone reads.
              color: depressed ? theme.lightTone : theme.onToolbarButtonFill,
            ),
          ],
        ),
      ),
    );
  }
}
