import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';
import 'package:fluffychat/widgets/expandable_text.dart';

/// A role's goals as a list — each with its diamond — and, in a live
/// session, the buttons that end or reopen it. Shared by the chat's pull-down
/// and the start page's goals (#9929), which each draw their own handle.
class ActivityDropdownContent extends StatelessWidget {
  final List<ActivityRoleGoal> goals;
  final bool Function(ActivityRoleGoal) isGoalCompleted;
  final String? activeGoalId;

  final bool showEndForAll;
  final bool showEndForMe;
  final bool showWaitNotDone;

  final bool hasCompletedOwnGoals;
  final bool haveAllRolesCompletedAllGoals;

  final VoidCallback? finishActivityForAll;
  final VoidCallback? finishActivityForMe;
  final VoidCallback? continueActivity;

  /// Staging only: reports the goal's star as wrongly given (when it is
  /// [isGoalCompleted]) or wrongly withheld. Null everywhere else, which
  /// leaves the stars inert — the list is a learner's progress, and only the
  /// team's builds make it a reporting surface.
  ///
  /// The diamonds in the title row and on the start page stay inert: they
  /// open the list, and show no goal descriptions to report against
  /// (activity-session.instructions.md, "The goal header").
  final void Function(ActivityRoleGoal goal)? onReportStar;

  /// The gold share of an unearned goal's diamond, 0 to 1; none when null.
  final double Function(ActivityRoleGoal)? fillFor;

  const ActivityDropdownContent({
    super.key,
    required this.goals,
    required this.isGoalCompleted,
    this.fillFor,
    this.activeGoalId,
    this.showEndForAll = false,
    this.showEndForMe = false,
    this.showWaitNotDone = false,
    this.hasCompletedOwnGoals = false,
    this.haveAllRolesCompletedAllGoals = false,
    this.finishActivityForAll,
    this.finishActivityForMe,
    this.continueActivity,
    this.onReportStar,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final goldColor = theme.pangea.goldFixedDim;

    final buttons = <Widget>[
      if (showWaitNotDone)
        ElevatedButton(
          onPressed: continueActivity,
          style: ElevatedButton.styleFrom(
            side: BorderSide(
              color: theme.brightness == Brightness.light
                  ? theme.colorScheme.primary.withAlpha(120)
                  : theme.colorScheme.primaryContainer,
              width: 2,
            ),
            foregroundColor: theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surface,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                L10n.of(context).waitNotDone,
                style: TextStyle(fontSize: isColumnMode ? 16.0 : 12.0),
              ),
            ],
          ),
        ),
      if (showEndForMe)
        ElevatedButton(
          onPressed: finishActivityForMe,
          style: ElevatedButton.styleFrom(
            backgroundColor: hasCompletedOwnGoals
                ? goldColor
                : theme.colorScheme.primary,
            foregroundColor: hasCompletedOwnGoals
                ? theme.pangea.onGoldFixed
                : theme.colorScheme.onPrimary,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                L10n.of(context).completeActivityButton,
                style: TextStyle(fontSize: isColumnMode ? 16.0 : 12.0),
              ),
            ],
          ),
        ),
      if (showEndForAll)
        ElevatedButton(
          onPressed: finishActivityForAll,
          style: ElevatedButton.styleFrom(
            side: BorderSide(
              color: haveAllRolesCompletedAllGoals
                  ? theme.pangea.goldGraphic
                  : theme.brightness == Brightness.light
                  ? theme.colorScheme.primary.withAlpha(120)
                  : theme.colorScheme.primaryContainer,
              width: 2,
            ),
            foregroundColor: haveAllRolesCompletedAllGoals
                ? theme.pangea.gold
                : theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surface,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                L10n.of(context).endForAll,
                style: TextStyle(fontSize: isColumnMode ? 16.0 : 12.0),
              ),
            ],
          ),
        ),
    ];

    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The goals scroll within a fixed cap, so a long list never pushes
          // the buttons out of reach.
          if (goals.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: GoalHeaderConstants.goalsScrollMaxHeight,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final g in goals) ...[
                      const SizedBox(height: 10.0),
                      _GoalRow(
                        goal: g,
                        complete: isGoalCompleted(g),
                        isActive: g.id == activeGoalId,
                        fill: fillFor?.call(g) ?? 0.0,
                        onReportStar: onReportStar,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          // Pinned action buttons — always visible below the scroll.
          Padding(
            padding: EdgeInsets.fromLTRB(
              12.0,
              0.0,
              12.0,
              buttons.isEmpty ? 8.0 : 16.0,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final button in buttons) ...[
                  const SizedBox(height: 16.0),
                  button,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A single goal line: its diamond, its description and, once earned, what
/// it paid.
class _GoalRow extends StatelessWidget {
  final ActivityRoleGoal goal;
  final bool complete;
  final bool isActive;
  final double fill;

  /// Staging only — see [ActivityDropdownContent.onReportStar].
  final void Function(ActivityRoleGoal goal)? onReportStar;

  const _GoalRow({
    required this.goal,
    required this.complete,
    required this.isActive,
    this.fill = 0.0,
    this.onReportStar,
  });

  @override
  Widget build(BuildContext context) {
    final onReportStar = this.onReportStar;
    final Widget star = GoalStatusWidget(
      goal: goal,
      complete: complete,
      isActive: isActive,
      fill: fill,
      showLabel: false,
    );

    return Row(
      children: [
        if (onReportStar == null)
          star
        else
          // The star is the tap target, not the whole row: a report is a
          // deliberate act.
          Semantics(
            button: true,
            label: L10n.of(context).goalReportTitle,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onReportStar(goal),
              child: star,
            ),
          ),
        const SizedBox(width: 12.0),
        Expanded(
          // A long goal collapses behind its own "Show more" (#9318).
          child: ExpandableText(
            goal.description,
            maxLines: 2,
            style: TextStyle(
              fontSize: 15.0,
              height: 1.2,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        // What an earned goal added to the header's total.
        if (complete) ...[
          const SizedBox(width: 12.0),
          GoalXpText(L10n.of(context).goalXpAmount(kGoalXp)),
        ],
      ],
    );
  }
}
