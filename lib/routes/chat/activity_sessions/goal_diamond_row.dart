import 'package:flutter/material.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';

/// A role's goals as one row of diamonds, shared by the chat's title row and
/// the start page's goals (#9929). A row too wide for its space scales down
/// together rather than wrapping.
class GoalDiamondRow extends StatelessWidget {
  static const double spacing = 6.0;

  /// The row's width at full size.
  static double widthFor(int goalCount) => goalCount == 0
      ? 0.0
      : goalCount * GoalStatusWidget.diamondBox + (goalCount - 1) * spacing;

  final List<ActivityRoleGoal> goals;
  final bool Function(ActivityRoleGoal) isGoalCompleted;
  final String? activeGoalId;

  /// Whether these diamonds are where an earned goal's star flies to
  /// ([GoalStarAnimation]). Only one mounted row may be.
  final bool isStarTarget;

  const GoalDiamondRow({
    super.key,
    required this.goals,
    required this.isGoalCompleted,
    this.activeGoalId,
    this.isStarTarget = false,
  });

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: spacing,
      children: [
        for (final g in goals)
          GoalStatusWidget(
            goal: g,
            complete: isGoalCompleted(g),
            isActive: g.id == activeGoalId,
            showLabel: false,
            starTarget: isStarTarget
                ? ActivitySessionConstants.goalMenuStarTargetId(g.id)
                : null,
          ),
      ],
    ),
  );
}
