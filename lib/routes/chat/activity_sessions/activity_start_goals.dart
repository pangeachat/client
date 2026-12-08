import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_diamond_row.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_progress_mixin.dart';

/// The start page's goals, in its call-to-action section (#9929): the brief
/// before a session, where the chat's header is progress during one.
///
/// Closed: "Your goals" and what each pays, the diamonds in a row, and the
/// next goal under them. Tapping it opens the full list in the diamonds'
/// place; the section is anchored to the bottom of the page, so it grows
/// upward — the chat's pull-down, reversed.
class ActivityStartGoals extends StatefulWidget {
  final List<ActivityRoleGoal> goals;
  final Set<String> completedGoalIds;

  /// Whether to say what a goal pays: only for a session in the learner's
  /// current language, where its XP counts (#9559).
  final bool showGoalXp;

  const ActivityStartGoals({
    super.key,
    required this.goals,
    required this.completedGoalIds,
    this.showGoalXp = true,
  });

  @override
  State<ActivityStartGoals> createState() => _ActivityStartGoalsState();
}

class _ActivityStartGoalsState extends State<ActivityStartGoals>
    with GoalProgressMixin {
  bool _open = false;

  bool _isComplete(ActivityRoleGoal goal) =>
      widget.completedGoalIds.contains(goal.id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final goals = widget.goals;
    final active = firstIncompleteGoal(goals, _isComplete);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12.0),
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6.0,
            children: [
              Row(
                spacing: 8.0,
                children: [
                  Expanded(
                    child: Text(
                      l10n.yourGoals,
                      style: GoalHeaderConstants.bandLabelStyle,
                    ),
                  ),
                  if (widget.showGoalXp)
                    Text(
                      l10n.goalXpEach(kGoalXp),
                      style: GoalHeaderConstants.bandLabelStyle.copyWith(
                        color: theme.pangea.gold,
                      ),
                    ),
                  // Up while closed: the list opens upward.
                  Icon(_open ? Icons.expand_more : Icons.expand_less),
                ],
              ),
              AnimatedSize(
                duration: GoalHeaderConstants.openDuration,
                curve: GoalHeaderConstants.openCurve,
                alignment: Alignment.bottomCenter,
                child: _open
                    ? ActivityDropdownContent(
                        goals: goals,
                        isGoalCompleted: _isComplete,
                        activeGoalId: active?.id,
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4.0,
                        children: [
                          GoalDiamondRow(
                            goals: goals,
                            isGoalCompleted: _isComplete,
                            activeGoalId: active?.id,
                          ),
                          if (active != null)
                            SizedBox(
                              width: double.infinity,
                              child: Text(
                                active.description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: GoalHeaderConstants.bandLabelStyle,
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
