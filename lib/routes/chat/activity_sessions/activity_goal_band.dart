import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';

/// A live session's goals, as one tinted band under the chat's title row
/// (#9929). The whole band is the handle that opens and closes the goal
/// list, and its chevron never moves.
///
/// Closed: the diamonds and the session's XP, then the current goal (or the
/// gold "I'm done!" once every goal is earned). Open: a "Goals" label in the
/// diamonds' place, then the list's first goal; the rest hang under the band
/// in the same tint ([ActivityGoalPullDown]). Pinned messages sit below it.
///
/// The diamonds stay mounted while hidden, so they are always the fly-up
/// target ([GoalStarAnimation]). They carry no "+50": the XP a goal pays
/// bursts on the message that earned it instead.
class ActivityGoalBand extends StatelessWidget {
  /// Fixed, because the app bar must know its height before it lays out: the
  /// diamond line, then room for two lines of the goal.
  static const double fixedHeight = 88.0;

  final Room room;
  final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;
  final ValueNotifier<bool> visibilityNotifier;
  final void Function(bool) setShowDropdown;
  final VoidCallback onDone;

  const ActivityGoalBand({
    super.key,
    required this.room,
    required this.activeGoalNotifier,
    required this.visibilityNotifier,
    required this.setShowDropdown,
    required this.onDone,
  });

  static const TextStyle _labelStyle = TextStyle(
    fontSize: 14.0,
    height: 1.2,
    fontWeight: FontWeight.w600,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([activeGoalNotifier, visibilityNotifier]),
    builder: (context, _) {
      final theme = Theme.of(context);
      final l10n = L10n.of(context);
      final model = GoalHeaderModel(
        room,
        activeGoalOverride: activeGoalNotifier.value,
      );
      final open = visibilityNotifier.value;
      final goals = model.goals;
      final language = model.sessionLanguage;
      final activeId = model.ownRoleDone ? null : model.activeGoal?.id;

      final diamonds = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6.0,
        children: [
          for (final g in goals)
            GoalStatusWidget(
              goal: g,
              complete: model.isGoalCompleted(g),
              isActive: g.id == activeId,
              showLabel: false,
              starTarget: ActivitySessionConstants.goalMenuStarTargetId(g.id),
            ),
        ],
      );

      final Widget secondLine;
      if (open && goals.isNotEmpty) {
        // The list's first goal, laid out as the goals under the band are.
        final first = goals.first;
        final isActive = first.id == model.activeGoal?.id;
        secondLine = Row(
          children: [
            GoalStatusWidget(
              goal: first,
              complete: model.isGoalCompleted(first),
              isActive: isActive,
              showLabel: false,
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Text(
                first.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15.0,
                  height: 1.2,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ],
        );
      } else if (goals.isNotEmpty && model.showDoneButtonHint) {
        secondLine = Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            height: 32.0,
            child: ElevatedButton(
              onPressed: onDone,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.pangea.goldFixedDim,
                foregroundColor: theme.pangea.onGoldFixed,
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
              ),
              child: Text(
                l10n.completeActivityButton,
                style: const TextStyle(fontSize: 13.0),
              ),
            ),
          ),
        );
      } else {
        secondLine = Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            // In line with the first diamond's glyph, not its padded box.
            padding: const EdgeInsetsDirectional.only(start: 4.0),
            child: Text(
              goals.isEmpty
                  ? l10n.activityActions
                  : model.ownRoleDone
                  ? l10n.goals
                  : model.activeGoal?.description ?? l10n.goals,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _labelStyle,
            ),
          ),
        );
      }

      return Material(
        color: GoalHeaderConstants.bandColor(
          theme,
          isComplete: model.allComplete,
        ),
        child: InkWell(
          onTap: () => setShowDropdown(!open),
          child: SizedBox(
            height: fixedHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12.0,
                vertical: 6.0,
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: GoalStatusWidget.diamondBox,
                    child: Row(
                      children: [
                        Expanded(
                          child: goals.isEmpty
                              ? const SizedBox.shrink()
                              : AnimatedCrossFade(
                                  duration: FluffyThemes.animationDuration,
                                  alignment: AlignmentDirectional.centerStart,
                                  crossFadeState: open
                                      ? CrossFadeState.showSecond
                                      : CrossFadeState.showFirst,
                                  // A narrow band scales the diamonds down
                                  // together rather than wrapping them.
                                  firstChild: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: diamonds,
                                    ),
                                  ),
                                  secondChild: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        start: 4.0,
                                      ),
                                      child: Text(
                                        l10n.goals,
                                        style: _labelStyle,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        // The offer to switch to the session's language.
                        ContextLanguageSwitchTarget(
                          contentLanguage: language,
                          builder: (context, canSwitch) => !canSwitch
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    end: 8.0,
                                  ),
                                  child: LanguageFlagChip(
                                    language: language,
                                    langCode: language!.langCode,
                                    width: GoalHeaderConstants.chevronSlot,
                                    height: 16.0,
                                    fontSize: 8.0,
                                    radius: 2.0,
                                    borderWidth: 1.0,
                                    alwaysShowCode: false,
                                    tintColor: theme.pangea.warningGraphic,
                                  ),
                                ),
                        ),
                        if (goals.isNotEmpty) GoalHeaderSessionXp(room: room),
                        const SizedBox(width: 8.0),
                        SizedBox(
                          width: GoalHeaderConstants.chevronSlot,
                          child: Icon(
                            open ? Icons.expand_less : Icons.expand_more,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: secondLine),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
