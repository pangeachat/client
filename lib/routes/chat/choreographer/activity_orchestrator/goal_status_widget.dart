import 'package:flutter/material.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/filling_goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';

class GoalStatusWidget extends StatelessWidget {
  /// A bare diamond's box: the 28 icon plus 4 padding a side.
  static const double diamondBox = 36.0;

  /// The box of an enlarged active diamond: the 36 icon plus 4 a side.
  static const double activeDiamondBox = 44.0;

  /// The circle behind the current goal's diamond: a purple, because the
  /// diamond's own unearned grey would disappear into a neutral wash, and
  /// the one in each theme the gold still clears 3:1 on (#10084).
  static Color highlightIn(ThemeData theme) =>
      theme.brightness == Brightness.light
      ? theme.colorScheme.primaryFixed
      : theme.colorScheme.inversePrimary;

  final ActivityRoleGoal goal;
  final bool complete;

  final bool isActive;

  /// Whether the active goal's diamond is drawn bigger, as in the chat's
  /// title row. A list keeps one size so its labels line up.
  final bool enlargeActive;

  /// The gold share of an unearned goal in progress, 0 to 1.
  final double fill;
  final bool showLabel;

  final TextStyle textStyle;
  final String? starTarget;

  const GoalStatusWidget({
    required this.goal,
    required this.complete,
    this.isActive = false,
    this.enlargeActive = false,
    this.fill = 0.0,
    this.showLabel = true,
    this.textStyle = const TextStyle(fontSize: 15),
    this.starTarget,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // A goal is a diamond, never a star: the star marks the Learning
    // Objective this goal pays into (quests.instructions.md).
    Widget icon = FillingGoalDiamond(
      earned: complete,
      fill: fill,
      size: isActive && enlargeActive ? 36.0 : 28.0,
    );

    // Every star sits in the same padded box so active and inactive stars line
    // up with each other; only the active one fills its box with a highlight.
    icon = Container(
      padding: const EdgeInsets.all(4.0),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isActive ? highlightIn(theme) : null,
      ),
      child: icon,
    );

    final starTarget = this.starTarget;
    if (starTarget != null) {
      icon = CompositedTransformTarget(
        link: MatrixState.pAnyState.layerLinkAndKey(starTarget).link,
        child: Container(
          key: MatrixState.pAnyState.layerLinkAndKey(starTarget).key,
          child: icon,
        ),
      );
    }

    if (!showLabel) return icon;

    return Row(
      spacing: 12.0,
      children: [
        icon,
        Flexible(child: Text(goal.description, style: textStyle)),
      ],
    );
  }
}
