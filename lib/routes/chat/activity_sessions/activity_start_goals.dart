import 'package:flutter/material.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_diamond_row.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_progress_mixin.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';

/// The start page's goals, in its call-to-action section (#9929): the brief
/// before a session, where the chat's header is progress during one.
///
/// One row holds the diamonds in its middle and what each pays at its end (above
/// them on a page too narrow for both at full size); closed, the next goal sits under it. Tapping opens the full list in
/// the goal's place; the section is anchored to the bottom of the page, so it grows
/// upward — the chat's pull-down, reversed.
class ActivityStartGoals extends StatefulWidget {
  final List<ActivityRoleGoal> goals;
  final Set<String> completedGoalIds;

  /// Whether to say what a goal pays: only for a session in the learner's
  /// current language, where its XP counts (#9559).
  final bool showGoalXp;

  /// Called once the block is on the page, having taken some of its height,
  /// and again once it has opened and grown.
  final VoidCallback? onShown;

  /// Names the block for assistive tech: goals or questions.
  final ActivityMode mode;

  const ActivityStartGoals({
    super.key,
    required this.goals,
    required this.completedGoalIds,
    this.showGoalXp = true,
    this.onShown,
    this.mode = ActivityMode.roleplay,
  });

  @override
  State<ActivityStartGoals> createState() => _ActivityStartGoalsState();
}

class _ActivityStartGoalsState extends State<ActivityStartGoals>
    with GoalProgressMixin {
  bool _open = false;

  static const double _gap = 8.0;

  /// The side slots' width: no narrower than keeps the XP legible, no wider
  /// than it needs.
  static const double _minSide = 84.0;
  static const double _maxSide = 120.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onShown?.call();
    });
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (!_open) return;
    // Once the list has grown upward, bring the role cards back into view.
    Future.delayed(GoalHeaderConstants.openDuration, () {
      if (mounted) widget.onShown?.call();
    });
  }

  bool _isComplete(ActivityRoleGoal goal) =>
      widget.completedGoalIds.contains(goal.id);

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final goals = widget.goals;
    final active = firstIncompleteGoal(goals, _isComplete);

    return Material(
      type: MaterialType.transparency,
      child: FocusRingTapTarget(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12.0),
        ),
        label: widget.mode.goalsLabel(l10n),
        expanded: _open,
        excludeChildSemantics: false,
        onTap: _toggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6.0,
            children: [
              // The diamonds in the row's exact middle, as in the chat: what
              // a goal pays sits at the end in a slot mirrored at the start.
              // When those slots would squeeze the diamonds below full size,
              // what a goal pays moves above them and the diamonds take the
              // whole width, shrinking only past that.
              LayoutBuilder(
                builder: (context, constraints) {
                  final diamondsWidth = GoalDiamondRow.widthFor(
                    goals.length,
                    hasActive: active != null,
                  );
                  final diamonds = GoalDiamondRow(
                    goals: goals,
                    isGoalCompleted: _isComplete,
                    activeGoalId: active?.id,
                  );
                  if (!widget.showGoalXp) return Center(child: diamonds);
                  final xp = FittedBox(
                    fit: BoxFit.scaleDown,
                    child: GoalXpText(l10n.goalXpEach(kGoalXp)),
                  );
                  final sidesFit =
                      constraints.maxWidth >=
                      diamondsWidth + 2 * (_minSide + _gap);
                  if (!sidesFit) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4.0,
                      children: [
                        Center(child: xp),
                        Center(child: diamonds),
                      ],
                    );
                  }
                  final side =
                      ((constraints.maxWidth - diamondsWidth) / 2 - _gap).clamp(
                        _minSide,
                        _maxSide,
                      );
                  return Row(
                    spacing: _gap,
                    children: [
                      SizedBox(width: side),
                      Expanded(child: Center(child: diamonds)),
                      SizedBox(
                        width: side,
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: xp,
                        ),
                      ),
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
