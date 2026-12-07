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
/// Closed: the diamonds and the session's XP, then the current goal (or,
/// once every goal is earned, a line saying to tap when done chatting). Open: a "Goals" label in the
/// diamonds' place, then the list's first goal; the rest hang under the band
/// in the same tint ([ActivityGoalPullDown]). Pinned messages sit below it.
///
/// The diamonds stay mounted while hidden, so they are always the fly-up
/// target ([GoalStarAnimation]). They carry no "+50": the XP a goal pays
/// bursts on the message that earned it instead.
class ActivityGoalBand extends StatelessWidget {
  /// The band's height for a pane [width] wide. The app bar must know it
  /// before it lays out, so the closed band is measured: the diamond line,
  /// then one or two lines of text, with nothing reserved for a second line
  /// that isn't there.
  static double heightFor(
    BuildContext context, {
    required Room room,
    required ActivityRoleGoal? activeGoal,
    required bool open,
    required double width,
  }) {
    final model = GoalHeaderModel(room, activeGoalOverride: activeGoal);
    const chrome = _verticalPadding * 2 + GoalStatusWidget.diamondBox;
    if (open && model.goals.isNotEmpty) {
      return chrome + GoalStatusWidget.diamondBox;
    }
    final painter = TextPainter(
      text: TextSpan(
        text: _closedText(L10n.of(context), model),
        style: DefaultTextStyle.of(context).style.merge(_labelStyle),
      ),
      maxLines: 2,
      textDirection: Directionality.of(context),
      textAlign: TextAlign.center,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width - _horizontalPadding * 2);
    final textHeight = painter.height;
    painter.dispose();
    return chrome + _diamondTextGap + textHeight.ceilToDouble() + _textGap;
  }

  static const double _verticalPadding = 4.0;
  static const double _horizontalPadding = 12.0;

  /// Between the diamonds and the text under them.
  static const double _diamondTextGap = 4.0;
  static const double _textGap = 6.0;

  /// What the closed band reads under its diamonds.
  static String _closedText(L10n l10n, GoalHeaderModel model) =>
      model.goals.isEmpty
      ? l10n.activityActions
      : model.showDoneButtonHint
      ? l10n.allGoalsCompletedHint
      : model.ownRoleDone
      ? l10n.goals
      : model.activeGoal?.description ?? l10n.goals;

  final double height;
  final Room room;
  final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;
  final ValueNotifier<bool> visibilityNotifier;
  final void Function(bool) setShowDropdown;

  const ActivityGoalBand({
    super.key,
    required this.room,
    required this.activeGoalNotifier,
    required this.visibilityNotifier,
    required this.setShowDropdown,
    required this.height,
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
      } else {
        secondLine = Align(
          alignment: Alignment.topCenter,
          child: Text(
            _closedText(l10n, model),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _labelStyle,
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
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: _horizontalPadding,
                vertical: _verticalPadding,
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: GoalStatusWidget.diamondBox,
                    // The session's XP at the far left and the chevron at
                    // the far right, each in a slot of the same width so the
                    // diamonds stay centred.
                    child: Row(
                      children: [
                        SizedBox(
                          width: GoalHeaderConstants.xpSlot,
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 4.0,
                                children: [
                                  // The offer to switch to the session's
                                  // language.
                                  ContextLanguageSwitchTarget(
                                    contentLanguage: language,
                                    builder: (context, canSwitch) => !canSwitch
                                        ? const SizedBox.shrink()
                                        : LanguageFlagChip(
                                            language: language,
                                            langCode: language!.langCode,
                                            width:
                                                GoalHeaderConstants.chevronSlot,
                                            height: 16.0,
                                            fontSize: 8.0,
                                            radius: 2.0,
                                            borderWidth: 1.0,
                                            alwaysShowCode: false,
                                            tintColor:
                                                theme.pangea.warningGraphic,
                                          ),
                                  ),
                                  if (goals.isNotEmpty)
                                    GoalHeaderSessionXp(room: room),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: goals.isEmpty
                              ? const SizedBox.shrink()
                              : AnimatedCrossFade(
                                  duration: FluffyThemes.animationDuration,
                                  crossFadeState: open
                                      ? CrossFadeState.showSecond
                                      : CrossFadeState.showFirst,
                                  // A narrow band scales the diamonds down
                                  // together rather than wrapping them.
                                  firstChild: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: diamonds,
                                    ),
                                  ),
                                  secondChild: Center(
                                    child: Text(l10n.goals, style: _labelStyle),
                                  ),
                                ),
                        ),
                        SizedBox(
                          width: GoalHeaderConstants.xpSlot,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Icon(
                              open ? Icons.expand_less : Icons.expand_more,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: open ? 0.0 : _diamondTextGap),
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
