import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';

/// An XP amount beside an activity's goals, drawn one way wherever it shows
/// (#9929): a sparkle and the amount in the gold that reads as text. Used
/// for a session's running total in the chat's goal band and for what each
/// goal pays on the start page.
class GoalXpText extends StatelessWidget {
  final String text;

  const GoalXpText(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 3.0,
      children: [
        // Decorative: the amount beside it says it.
        ExcludeSemantics(
          child: Icon(
            Icons.auto_awesome,
            size: 14.0,
            color: theme.pangea.goldGraphic,
          ),
        ),
        Text(
          text,
          maxLines: 1,
          style: GoalHeaderConstants.bandLabelStyle.copyWith(
            // The text gold: 4.5:1 on the surface and on the gold band.
            color: theme.pangea.gold,
            fontWeight: FontWeight.w700,
            height: 1.0,
          ),
        ),
      ],
    );
  }
}
