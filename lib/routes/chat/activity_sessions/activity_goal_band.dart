import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';

/// A live session's goal band, tinted, under the chat's title row (#9929).
/// The whole band opens and closes the goal list, and its chevron never
/// moves; the diamonds themselves sit in the title row ([ActivityGoalTitle]).
///
/// Closed: the session's XP, then the current goal (or, once every goal is
/// earned, a line saying to tap when done chatting). Open: a "Goals" label,
/// with the goals hanging under the band in the same colour
/// ([ActivityGoalPullDown]). The band keeps one height open and closed, so
/// the app bar never jumps as the list moves.
class ActivityGoalBand extends StatelessWidget {
  /// The band's height for a pane [width] wide. The app bar must know it
  /// before it lays out, so the closed band is measured: the diamond line,
  /// then one or two lines of text, with nothing reserved for a second line
  /// that isn't there.
  static double heightFor(
    BuildContext context, {
    required Room room,
    required ActivityRoleGoal? activeGoal,
    required double width,
  }) {
    final model = GoalHeaderModel(room, activeGoalOverride: activeGoal);
    const chrome = _verticalPadding * 2;
    final painter =
        TextPainter(
          text: TextSpan(
            text: _closedText(L10n.of(context), model),
            style: _textStyle(context),
          ),
          maxLines: _closedMaxLines,
          textDirection: Directionality.of(context),
          textAlign: TextAlign.center,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(
          maxWidth:
              width - _horizontalPadding * 2 - GoalHeaderConstants.xpSlot * 2,
        );
    final textHeight = painter.height.ceilToDouble();
    painter.dispose();
    return chrome +
        (textHeight + _textGap > _closedMinRow
            ? textHeight + _textGap
            : _closedMinRow);
  }

  /// The band's text style, the same when measured as when drawn.
  static TextStyle _textStyle(BuildContext context) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).merge(
        GoalHeaderConstants.bandLabelStyle,
      );

  static const int _closedMaxLines = 3;
  static const double _closedMinRow = 32.0;
  static const double _verticalPadding = 4.0;
  static const double _horizontalPadding = 12.0;

  static const double _textGap = 6.0;

  /// What the closed band reads.
  static String _closedText(L10n l10n, GoalHeaderModel model) =>
      model.goals.isEmpty
      ? l10n.activityActions
      : model.showDoneButtonHint
      ? l10n.allGoalsCompletedHint
      // A learner who has wrapped up has no current goal to name.
      : model.ownRoleDone
      ? ''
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

      final showList = open && goals.isNotEmpty;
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
                    height: height - _verticalPadding * 2,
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
                          child: AnimatedSwitcher(
                            duration: GoalHeaderConstants.openDuration,
                            child: Text(
                              showList ? l10n.goals : _closedText(l10n, model),
                              key: ValueKey(showList),
                              maxLines: _closedMaxLines,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: _textStyle(context),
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
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
