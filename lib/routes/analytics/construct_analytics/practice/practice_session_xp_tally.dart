import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';

/// The XP a practice session's answers have earned so far, signed, at the
/// right of its progress bar: a wrong answer's loss shows as the total falls.
class PracticeSessionXpTally extends StatelessWidget {
  final int xp;

  const PracticeSessionXpTally({required this.xp, super.key});

  static String format(int xp) => xp < 0 ? '−${-xp} XP' : '+$xp XP';

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: FluffyThemes.animationDuration,
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: Text(
        format(xp),
        key: ValueKey(xp),
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }
}
