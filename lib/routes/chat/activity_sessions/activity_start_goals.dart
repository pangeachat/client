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
/// One row holds "Your goals", the diamonds in its middle and what each
/// pays; closed, the next goal sits under it. Tapping opens the full list in
/// the goal's place; the section is anchored to the bottom of the page, so it grows
/// upward — the chat's pull-down, reversed.
class ActivityStartGoals extends StatefulWidget {
  final List<ActivityRoleGoal> goals;
  final Set<String> completedGoalIds;

  /// Whether to say what a goal pays: only for a session in the learner's
  /// current language, where its XP counts (#9559).
  final bool showGoalXp;

  /// Called once the block is on the page, having taken some of its height.
  final VoidCallback? onShown;

  const ActivityStartGoals({
    super.key,
    required this.goals,
    required this.completedGoalIds,
    this.showGoalXp = true,
    this.onShown,
  });

  @override
  State<ActivityStartGoals> createState() => _ActivityStartGoalsState();
}

class _ActivityStartGoalsState extends State<ActivityStartGoals>
    with GoalProgressMixin {
  bool _open = false;

  /// Room for the words on either side of the diamonds.
  static const double _sideWidth = 130.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onShown?.call();
    });
  }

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
              // The diamonds in the row's exact middle while the label and
              // what a goal pays both fit beside them; on a narrow page the
              // words keep their width and the diamonds shrink between them.
              LayoutBuilder(
                builder: (context, constraints) {
                  final roomy =
                      constraints.maxWidth >=
                      GoalDiamondRow.widthFor(goals.length) + _sideWidth * 2;
                  final label = Text(
                    l10n.yourGoals,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoalHeaderConstants.bandLabelStyle,
                  );
                  final diamonds = GoalDiamondRow(
                    goals: goals,
                    isGoalCompleted: _isComplete,
                    activeGoalId: active?.id,
                  );
                  final pays = Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: 4.0,
                    children: [
                      if (widget.showGoalXp)
                        Text(
                          l10n.goalXpEach(kGoalXp),
                          maxLines: 1,
                          style: GoalHeaderConstants.bandLabelStyle.copyWith(
                            color: theme.pangea.gold,
                          ),
                        ),
                      // Up while closed: the list opens upward.
                      Icon(_open ? Icons.expand_more : Icons.expand_less),
                    ],
                  );
                  return Row(
                    spacing: 8.0,
                    children: roomy
                        ? [
                            Expanded(child: label),
                            diamonds,
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: pays,
                              ),
                            ),
                          ]
                        : [
                            label,
                            Expanded(child: Center(child: diamonds)),
                            pays,
                          ],
                  );
                },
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
                    : active == null
                    ? const SizedBox(width: double.infinity)
                    : SizedBox(
                        width: double.infinity,
                        child: Text(
                          active.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: GoalHeaderConstants.bandLabelStyle,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
