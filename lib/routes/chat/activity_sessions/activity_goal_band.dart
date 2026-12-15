import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/expandable_text.dart';

/// A live session's goal band, under the chat's title row and in its colour
/// (#9929). The whole band opens and closes the goal list; the diamonds
/// themselves sit in the title row ([ActivityGoalTitle]).
///
/// Closed: the current goal in the exact middle (or, once every goal is
/// earned, a line saying to tap when done chatting), with the session's XP
/// at the end. Open: a "Goals" label, with the goals hanging under the band
/// in the same colour ([ActivityGoalPullDown]). The band keeps one height
/// open and closed, so the app bar never jumps as the list moves.
class ActivityGoalBand extends StatelessWidget {
  /// The band's height for a pane [width] wide. The app bar must know it
  /// before it lays out, so the text is measured: a long goal cut at
  /// [_closedMaxLines], or in full once [expanded] by its "Show more".
  static double heightFor(
    BuildContext context, {
    required Room room,
    required ActivityRoleGoal? activeGoal,
    required bool callSaving,
    required double width,
    bool expanded = false,
    double maxHeight = double.infinity,
  }) {
    final l10n = L10n.of(context);
    final model = GoalHeaderModel(
      room,
      activeGoalOverride: activeGoal,
      callSaving: callSaving,
    );
    const chrome = _verticalPadding * 2;
    final text = _closedText(l10n, model);
    final maxWidth =
        width - _horizontalPadding * 2 - GoalHeaderConstants.xpSlot * 2;
    double measure(String text, int? maxLines) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _textStyle(context)),
        maxLines: maxLines,
        textDirection: Directionality.of(context),
        textAlign: TextAlign.center,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: maxWidth);
      final height = painter.height.ceilToDouble();
      painter.dispose();
      return height;
    }

    var textHeight = measure(text, _closedMaxLines);
    if (expanded) {
      // The full text carries a "Show less" at its end.
      final full = measure('$text ${l10n.showLess}', null);
      if (full > textHeight) textHeight = full;
    }
    final hint = _hintText(model);
    if (hint.isNotEmpty) {
      final painter = TextPainter(
        text: TextSpan(text: hint, style: _hintStyle(context)),
        maxLines: _hintMaxLines,
        textDirection: Directionality.of(context),
        textAlign: TextAlign.center,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: maxWidth);
      textHeight += _hintGap + painter.height.ceilToDouble();
      painter.dispose();
    }
    final height =
        chrome +
        (textHeight + _textGap > _closedMinRow
            ? textHeight + _textGap
            : _closedMinRow);
    // An opened long goal never takes the chat from the composer: past
    // [maxHeight] its text scrolls inside the band.
    return expanded && height > maxHeight ? maxHeight : height;
  }

  /// The band's text style, the same when measured as when drawn.
  static TextStyle _textStyle(BuildContext context) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).merge(
        GoalHeaderConstants.bandLabelStyle,
      );

  /// The hint's style: smaller and softer than the goal above it.
  static TextStyle _hintStyle(BuildContext context) =>
      _textStyle(context).copyWith(
        fontSize: (_textStyle(context).fontSize ?? 14.0) * 0.85,
        fontStyle: FontStyle.italic,
        fontWeight: FontWeight.normal,
      );

  /// What would add the learner's next step on the current goal (#10084),
  /// shown under it while it is part done. Empty whenever the band is not
  /// naming the current goal.
  static String _hintText(GoalHeaderModel model) {
    if (model.goals.isEmpty ||
        (model.callSaving && !model.ownRoleDone) ||
        model.showDoneButtonHint ||
        model.ownRoleDone ||
        model.activeGoal == null) {
      return '';
    }
    return model.activeGoalProgress?.hint ?? '';
  }

  static const int _hintMaxLines = 2;
  static const double _hintGap = 2.0;
  static const int _closedMaxLines = 3;
  static const double _closedMinRow = 32.0;
  static const double _verticalPadding = 4.0;
  static const double _horizontalPadding = 12.0;

  static const double _textGap = 6.0;

  /// What the closed band reads.
  static String _closedText(L10n l10n, GoalHeaderModel model) =>
      model.goals.isEmpty
      ? l10n.activityActions
      : model.callSaving && !model.ownRoleDone
      ? l10n.activityCallSaving
      : model.showDoneButtonHint
      ? _mode(model.room).allGoalsDoneHint(l10n, touch: PlatformInfos.isMobile)
      // A learner who has wrapped up has no current goal to name.
      : model.ownRoleDone
      ? ''
      : model.activeGoal?.description ?? _mode(model.room).goalsLabel(l10n);

  /// The room's mode, which words the band: goals in a roleplay, questions
  /// in a discussion.
  static ActivityMode _mode(Room room) =>
      room.activityMode ?? ActivityMode.roleplay;

  final double height;
  final Room room;
  final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;
  final ValueNotifier<bool> visibilityNotifier;
  final void Function(bool) setShowDropdown;

  /// Whether this learner's call is being saved ([CallSavingGap]), read by
  /// the screen so the band's [height] was measured for the same text.
  final bool callSaving;

  /// Whether a long goal's "Show more" has been tapped.
  final ValueNotifier<bool> expandedNotifier;

  const ActivityGoalBand({
    super.key,
    required this.room,
    required this.activeGoalNotifier,
    required this.visibilityNotifier,
    required this.setShowDropdown,
    required this.expandedNotifier,
    required this.callSaving,
    required this.height,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      activeGoalNotifier,
      visibilityNotifier,
      expandedNotifier,
    ]),
    builder: (context, _) {
      final theme = Theme.of(context);
      final l10n = L10n.of(context);
      final model = GoalHeaderModel(
        room,
        activeGoalOverride: activeGoalNotifier.value,
        callSaving: callSaving,
      );
      final open = visibilityNotifier.value;
      final goals = model.goals;
      final language = model.sessionLanguage;

      final showList = open && goals.isNotEmpty;
      final progress = model.activeGoalProgress;
      return Material(
        color: GoalHeaderConstants.bandColor(
          theme,
          isComplete: model.allComplete,
        ),
        child: FocusRingTapTarget(
          shape: const RoundedRectangleBorder(),
          label: _mode(room).goalsLabel(l10n),
          expanded: open,
          // The "Show more" and the language offer inside stay their own
          // controls.
          excludeChildSemantics: false,
          onTap: () => setShowDropdown(!open),
          child: SizedBox(
            height: height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _horizontalPadding,
                      vertical: _verticalPadding,
                    ),
                    // The language offer at the start and the session's XP at the
                    // end, each in a slot of the same width, so the text between
                    // them sits in the band's exact middle and never under either.
                    child: Row(
                      children: [
                        SizedBox(
                          width: GoalHeaderConstants.xpSlot,
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            // The offer to switch to the session's language.
                            child: ContextLanguageSwitchTarget(
                              contentLanguage: language,
                              builder: (context, canSwitch) => !canSwitch
                                  ? const SizedBox.shrink()
                                  : LanguageFlagChip(
                                      language: language,
                                      langCode: language!.langCode,
                                      width: 24.0,
                                      height: 16.0,
                                      fontSize: 8.0,
                                      radius: 2.0,
                                      borderWidth: 1.0,
                                      alwaysShowCode: false,
                                      tintColor: theme.pangea.warningGraphic,
                                    ),
                            ),
                          ),
                        ),
                        Expanded(
                          // Both lines stay mounted and cross-fade. A switcher
                          // that swaps them keeps the outgoing copies, and quick
                          // taps left it holding two of the same line, which broke
                          // the band's layout.
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              _BandLine(
                                visible: showList,
                                child: Text(
                                  _mode(room).goalsLabel(l10n),
                                  textAlign: TextAlign.center,
                                  style: _textStyle(context),
                                ),
                              ),
                              _BandLine(
                                visible: !showList,
                                // A long goal is cut with "Show more", which opens
                                // it in place, as the old header did.
                                // Scrolls when an opened goal is taller than the
                                // band's capped height ([heightFor]'s maxHeight).
                                child: LayoutBuilder(
                                  builder: (context, line) =>
                                      SingleChildScrollView(
                                        child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                            minHeight: line.maxHeight,
                                          ),
                                          child: Center(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                ExpandableText(
                                                  _closedText(l10n, model),
                                                  maxLines: _closedMaxLines,
                                                  textAlign: TextAlign.center,
                                                  style: _textStyle(context),
                                                  expanded:
                                                      expandedNotifier.value,
                                                  onExpandedChanged:
                                                      (expanded) =>
                                                          expandedNotifier
                                                                  .value =
                                                              expanded,
                                                ),
                                                if (_hintText(model).isNotEmpty)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          top: _hintGap,
                                                        ),
                                                    child: Text(
                                                      _hintText(model),
                                                      key: const ValueKey(
                                                        'goal-progress-hint',
                                                      ),
                                                      maxLines: _hintMaxLines,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: _hintStyle(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: GoalHeaderConstants.xpSlot,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: goals.isEmpty
                                ? null
                                : FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: GoalHeaderSessionXp(room: room),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Steps done toward the current goal, plain for now (#10084).
                if (progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      key: const ValueKey('goal-progress-bar'),
                      value: progress.fraction,
                      minHeight: 4.0,
                      color: theme.pangea.goldGraphic,
                      backgroundColor: theme.pangea.goldGraphic.withAlpha(50),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// One of the band's two lines, faded in while [visible] and out of the way
/// of taps and screen readers while not.
class _BandLine extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _BandLine({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: ExcludeSemantics(
      excluding: !visible,
      child: ExcludeFocus(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          duration: GoalHeaderConstants.openDuration,
          curve: GoalHeaderConstants.openCurve,
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    ),
  );
}
