import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_label.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_xp_label.dart';
import 'package:fluffychat/widgets/expandable_text.dart';

class ActivityDropdownContent extends StatelessWidget {
  final List<ActivityRoleGoal> goals;
  final bool Function(ActivityRoleGoal) isGoalCompleted;
  final String? activeGoalId;
  final VoidCallback onToggle;

  /// No-goals fallback: the top toggle row shows this title instead of a goal.
  final String? title;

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
  /// The collapsed header deliberately has no equivalent: its whole top row is
  /// the toggle that opens this list, and the stars sit in the middle of it,
  /// so reporting would take taps from opening it — and it shows no goal
  /// descriptions, so the reporter could not read what they report. The
  /// read-only lists stay inert too: the start page has no session to report
  /// against, and the summary's list follows the participant picker, so a star
  /// there is as likely somebody else's (activity-session.instructions.md, "The
  /// goal header").
  final void Function(ActivityRoleGoal goal)? onReportStar;

  /// What each earned goal paid, shown as a small gold "+N" at the end of
  /// its row; null shows none.
  final int? goalXp;

  /// The session's XP so far (#9559). When set, the top row is the XP at the
  /// far left and the collapse chevron at the far right, and every goal —
  /// the first included — lists below it, as the collapsed header keeps the
  /// same XP in the same place. Null keeps the first goal pinned beside the
  /// chevron (the start and summary pages).
  final Widget? sessionXp;

  /// The live session's pull-down (#9929): the row under the chat's title is
  /// its close handle and already shows the first goal, so this draws no top
  /// row of its own and lists the goals after the first.
  final bool headerless;

  /// With [headerless], lists the first goal too: the start and summary
  /// pages, whose handle shows only "Goals".
  final bool listFirstGoal;

  const ActivityDropdownContent({
    super.key,
    required this.goals,
    required this.isGoalCompleted,
    required this.onToggle,
    this.activeGoalId,
    this.title,
    this.showEndForAll = false,
    this.showEndForMe = false,
    this.showWaitNotDone = false,
    this.hasCompletedOwnGoals = false,
    this.haveAllRolesCompletedAllGoals = false,
    this.finishActivityForAll,
    this.finishActivityForMe,
    this.continueActivity,
    this.onReportStar,
    this.goalXp,
    this.sessionXp,
    this.headerless = false,
    this.listFirstGoal = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final goldColor = theme.pangea.goldFixedDim;

    // The top row is the only toggle target. Padding is applied by the InkWell
    // wrapper below so its hover highlight matches the collapsed header.
    final sessionXp = this.sessionXp;
    final xpTopRow = sessionXp != null && goals.isNotEmpty;
    final allGoalsScroll = xpTopRow || headerless;
    final Widget topRow = xpTopRow
        ? Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: sessionXp,
                ),
              ),
              const SizedBox(
                width: GoalHeaderConstants.chevronSlot,
                child: Icon(Icons.expand_less),
              ),
            ],
          )
        : goals.isEmpty
        ? Row(
            children: [
              const SizedBox(width: GoalHeaderConstants.chevronSlot),
              Expanded(child: Center(child: GoalHeaderLabel(title ?? ''))),
              const SizedBox(
                width: GoalHeaderConstants.chevronSlot,
                child: Icon(Icons.expand_less),
              ),
            ],
          )
        : _GoalRow(
            goal: goals.first,
            complete: isGoalCompleted(goals.first),
            isActive: goals.first.id == activeGoalId,
            isTop: true,
            onReportStar: onReportStar,
            goalXp: goalXp,
          );

    final restGoals = headerless && listFirstGoal
        ? goals
        : headerless
        ? goals.skip(1).toList()
        : allGoalsScroll
        ? goals
        : goals.length > 1
        ? goals.skip(1).toList()
        : const <ActivityRoleGoal>[];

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
          // Pinned close handle / toggle. The InkWell wraps the top padding and
          // spans the full width so its hover highlight matches the collapsed
          // header (rather than being inset and starting below the padding).
          if (!headerless)
            InkWell(
              onTap: onToggle,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 12.0,
                  vertical: GoalHeaderConstants.topPadding(context),
                ),
                child: topRow,
              ),
            ),
          // The remaining goals scroll within a fixed cap so a long list can't
          // grow to cover the roles. Scrolling here never dismisses the menu.
          if (restGoals.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: allGoalsScroll
                    ? GoalHeaderConstants.allGoalsScrollMaxHeight
                    : GoalHeaderConstants.goalsScrollMaxHeight,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final g in restGoals) ...[
                      const SizedBox(height: 10.0),
                      _GoalRow(
                        goal: g,
                        complete: isGoalCompleted(g),
                        isActive: g.id == activeGoalId,
                        isTop: false,
                        onReportStar: onReportStar,
                        goalXp: goalXp,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          // Pinned action buttons — always visible below the scroll.
          Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 0.0, 12.0, 16.0),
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

/// A single goal line: its star, its description, and — on the pinned top row
/// only — room for the collapse chevron.
class _GoalRow extends StatelessWidget {
  final ActivityRoleGoal goal;
  final bool complete;
  final bool isActive;

  /// Only the top row leaves room for the chevron; the rest run to the edge.
  final bool isTop;

  /// Staging only — see [ActivityDropdownContent.onReportStar].
  final void Function(ActivityRoleGoal goal)? onReportStar;

  /// See [ActivityDropdownContent.goalXp].
  final int? goalXp;

  const _GoalRow({
    required this.goal,
    required this.complete,
    required this.isActive,
    required this.isTop,
    this.onReportStar,
    this.goalXp,
  });

  @override
  Widget build(BuildContext context) {
    final onReportStar = this.onReportStar;
    final goalXp = this.goalXp;
    final Widget star = GoalStatusWidget(
      goal: goal,
      complete: complete,
      isActive: isActive,
      showLabel: false,
    );

    return Row(
      children: [
        if (onReportStar == null)
          star
        else
          // The star is the tap target, not the whole row: on the top row the
          // row itself collapses the list, and a report is a deliberate act
          // that should not share a target with closing the menu.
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
          // A long goal collapses behind its own "Show more" (#9318). On the
          // top row that control sits inside the collapse toggle and takes
          // its own taps; the rest of the row still collapses the list.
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
        if (goalXp != null && complete)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8.0),
            child: GoalXpLabel(xp: goalXp),
          ),
        if (isTop)
          const SizedBox(
            width: GoalHeaderConstants.chevronSlot,
            child: Icon(Icons.expand_less),
          ),
      ],
    );
  }
}
