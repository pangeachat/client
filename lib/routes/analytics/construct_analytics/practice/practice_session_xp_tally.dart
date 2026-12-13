import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';

/// The XP a practice session's answers have earned so far, at the right of
/// its progress bar, in the look an activity session's running XP has in its
/// goal header (Will, 2026-12-13). A wrong answer's loss shows as the total
/// falls, below zero if it must.
class PracticeSessionXpTally extends StatelessWidget {
  final int xp;

  const PracticeSessionXpTally({required this.xp, super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: FluffyThemes.animationDuration,
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: GoalXpText(L10n.of(context).xpAmount(xp), key: ValueKey(xp)),
    );
  }
}
