import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_progress_mixin.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';

/// Read-only goal header for the start page and the summary
class ActivityGoalsDropdown extends StatefulWidget {
  final List<ActivityRoleGoal>? goals;
  final Set<String> completedGoalIds;
  final bool startCollapsed;

  /// Whether earned goals carry their "+50": only for a session in the
  /// learner's current language, where its XP counts (#9559).
  final bool showGoalXp;

  const ActivityGoalsDropdown({
    super.key,
    required this.goals,
    required this.completedGoalIds,
    this.startCollapsed = false,
    this.showGoalXp = true,
  });

  @override
  State<ActivityGoalsDropdown> createState() => _ActivityGoalsDropdownState();
}

class _ActivityGoalsDropdownState extends State<ActivityGoalsDropdown>
    with GoalProgressMixin {
  bool _visible = false;
  bool showDropdown = true;
  List<ActivityRoleGoal>? _displayGoals;

  @override
  void initState() {
    super.initState();
    _displayGoals = widget.goals;
    _visible = widget.goals != null && widget.goals!.isNotEmpty;
    showDropdown = !widget.startCollapsed;
  }

  @override
  void didUpdateWidget(covariant ActivityGoalsDropdown old) {
    super.didUpdateWidget(old);
    if (old.goals != widget.goals) {
      final hasGoals = widget.goals != null && widget.goals!.isNotEmpty;
      if (hasGoals) {
        // Selecting (or switching) a role opens the goals automatically.
        setState(() {
          _displayGoals = widget.goals;
          _visible = true;
          showDropdown = true;
        });
      } else {
        setState(() => _visible = false);
        Future.delayed(FluffyThemes.animationDuration, () {
          if (mounted) setState(() => _displayGoals = null);
        });
      }
    }
  }

  void _toggleShowDropdown() => setState(() => showDropdown = !showDropdown);

  bool _isGoalCompleted(ActivityRoleGoal goal) =>
      widget.completedGoalIds.contains(goal.id);

  @override
  Widget build(BuildContext context) {
    final goals = _displayGoals ?? const <ActivityRoleGoal>[];
    final active = firstIncompleteGoal(goals, _isGoalCompleted);
    final allComplete = goals.isNotEmpty && active == null;
    // A goal pays its XP into the session it is earned in; once any is
    // earned here, each earned goal's row in the list carries its "+50".
    final goalXp = widget.showGoalXp && goals.any(_isGoalCompleted)
        ? kGoalXp
        : null;

    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final radius = BorderRadius.circular(AppConfig.borderRadius);

    // Styled as the live session's header is (#9929): the diamonds, then the
    // current goal beside the chevron; open, a "Goals" handle over the list.
    return ClipRect(
      child: AnimatedAlign(
        duration: FluffyThemes.animationDuration,
        curve: Curves.easeInOut,
        heightFactor: _visible ? 1.0 : 0.0,
        alignment: Alignment.topCenter,
        child: goals.isEmpty
            ? const SizedBox(width: double.infinity)
            : Material(
                color: GoalHeaderConstants.bandColor(
                  theme,
                  isComplete: allComplete,
                ),
                elevation: 4.0,
                surfaceTintColor: Colors.transparent,
                borderRadius: radius,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: _toggleShowDropdown,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12.0,
                          vertical: 6.0,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4.0,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 6.0,
                                children: [
                                  for (final g in goals)
                                    GoalStatusWidget(
                                      goal: g,
                                      complete: _isGoalCompleted(g),
                                      isActive: g.id == active?.id,
                                      showLabel: false,
                                      starTarget:
                                          ActivitySessionConstants.goalMenuStarTargetId(
                                            g.id,
                                          ),
                                    ),
                                ],
                              ),
                            ),
                            Row(
                              children: [
                                const SizedBox(
                                  width: GoalHeaderConstants.chevronSlot,
                                ),
                                Expanded(
                                  child: Text(
                                    showDropdown || active == null
                                        ? l10n.goals
                                        : active.description,
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: GoalHeaderConstants.bandLabelStyle,
                                  ),
                                ),
                                SizedBox(
                                  width: GoalHeaderConstants.chevronSlot,
                                  child: Icon(
                                    showDropdown
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: FluffyThemes.animationDuration,
                      curve: Curves.easeInOut,
                      alignment: Alignment.topCenter,
                      child: showDropdown
                          ? ActivityDropdownContent(
                              goals: goals,
                              isGoalCompleted: _isGoalCompleted,
                              onToggle: _toggleShowDropdown,
                              activeGoalId: active?.id,
                              goalXp: goalXp,
                              headerless: true,
                              listFirstGoal: true,
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
