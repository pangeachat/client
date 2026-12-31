import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_timer_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// Where a finished session's XP came from: a line for each kind of right
/// answer, for wrong answers, hints and each bonus, then the total out of what the session could have paid. The lines appear one after
/// another, each counting up to its figure, and the total runs along with them
/// (Will, 2026-12-31). A hint shows no loss when it is taken, so this is where
/// its cost is seen.
class PracticeXpBreakdown extends StatefulWidget {
  /// Null while it is being measured, or when that failed: the lines then
  /// show with no figures, since one that may be wrong is worse than none.
  final PracticeSessionXp? xp;

  /// Whether [xp] is still on its way.
  final bool loading;

  final double accuracy;
  final int elapsedSeconds;

  const PracticeXpBreakdown({
    required this.xp,
    required this.loading,
    required this.accuracy,
    required this.elapsedSeconds,
    super.key,
  });

  /// How long one line takes to count.
  static const Duration perLine = Duration(milliseconds: 400);

  @override
  State<PracticeXpBreakdown> createState() => _PracticeXpBreakdownState();
}

typedef _Line = ({IconData icon, String label, int? xp});

class _PracticeXpBreakdownState extends State<PracticeXpBreakdown>
    with SingleTickerProviderStateMixin {
  late final AnimationController _count = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  @override
  void didUpdateWidget(PracticeXpBreakdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _start();
  }

  /// Counts once, when the figures are in.
  void _start() {
    if (widget.xp == null || _count.isAnimating || _count.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _count.value = 1.0;
      return;
    }
    _count.duration = PracticeXpBreakdown.perLine * _lines(context).length;
    _count.forward();
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  List<_Line> _lines(BuildContext context) {
    final l10n = L10n.of(context);
    final xp = widget.xp;
    return [
      if (xp == null)
        (icon: Icons.check, label: l10n.practiceRightAnswers, xp: null)
      else
        ..._rightLines(l10n, xp),
      if (xp != null && xp.wrongAnswers.count > 0)
        (
          icon: Icons.close,
          label: _times(l10n.practiceWrongAnswers, xp.wrongAnswers.count),
          xp: xp.wrongAnswers.xp,
        ),
      if (xp != null && xp.hints.count > 0)
        (
          icon: Icons.lightbulb_outline,
          label: _times(l10n.practiceHints, xp.hints.count),
          xp: xp.hints.xp,
        ),
      (
        icon: Icons.my_location,
        label: '${l10n.accuracy}: ${widget.accuracy.round()}%',
        xp: xp?.accuracyBonus,
      ),
      (
        icon: Icons.alarm,
        label:
            '${l10n.time}: '
            '${PracticeTimerWidget.formatTime(widget.elapsedSeconds)}',
        xp: xp?.speedBonus,
      ),
    ];
  }

  static String _times(String label, int count) => '$label × $count';

  /// Right answers by kind, in the order the start page lists the kinds. A
  /// kind with no line of its own shares the last one, so the lines always add
  /// up to the total.
  static List<_Line> _rightLines(L10n l10n, PracticeSessionXp xp) {
    final kinds = <(ConstructUseTypeEnum, IconData, String)>[
      (
        ConstructUseTypeEnum.corLM,
        PracticeStartPage.vocabIcon(PracticeExerciseTypeEnum.lemmaMeaning),
        l10n.practiceCorrectMeanings,
      ),
      (
        ConstructUseTypeEnum.em,
        PracticeStartPage.vocabIcon(PracticeExerciseTypeEnum.lemmaEmoji),
        l10n.practiceEmojisChosen,
      ),
      (
        ConstructUseTypeEnum.corLA,
        PracticeStartPage.vocabIcon(PracticeExerciseTypeEnum.lemmaAudio),
        l10n.practiceCorrectListening,
      ),
      (
        ConstructUseTypeEnum.corRA,
        PracticeStartPage.vocabIcon(PracticeExerciseTypeEnum.readAloud),
        l10n.practiceCorrectSpeaking,
      ),
      (
        ConstructUseTypeEnum.pvm,
        Symbols.graphic_eq,
        l10n.practiceOtherWordsSpoken,
      ),
      (
        ConstructUseTypeEnum.corGC,
        PracticeStartPage.grammarIcon(PracticeExerciseTypeEnum.grammarCategory),
        l10n.practiceCorrectGrammar,
      ),
      (
        ConstructUseTypeEnum.corGE,
        PracticeStartPage.grammarIcon(PracticeExerciseTypeEnum.grammarError),
        l10n.practiceMistakesCorrected,
      ),
    ];
    final named = {for (final (type, _, _) in kinds) type};
    var otherCount = 0;
    var otherXp = 0;
    for (final MapEntry(:key, :value) in xp.right.entries) {
      if (named.contains(key)) continue;
      otherCount += value.count;
      otherXp += value.xp;
    }
    return [
      for (final (type, icon, label) in kinds)
        if (xp.right[type] case final source?)
          (icon: icon, label: _times(label, source.count), xp: source.xp),
      if (otherCount > 0)
        (
          icon: Icons.check,
          label: _times(l10n.practiceRightAnswers, otherCount),
          xp: otherXp,
        ),
    ];
  }

  static String _signed(int xp) => xp < 0 ? '− ${-xp}' : '+ $xp';

  @override
  Widget build(BuildContext context) {
    final lines = _lines(context);
    return AnimatedBuilder(
      animation: _count,
      builder: (context, _) {
        // How far each line has counted, 0 to 1.
        double counted(int index) => Curves.easeOut.transform(
          (_count.value * lines.length - index).clamp(0.0, 1.0),
        );
        var total = 0;
        for (final (index, line) in lines.indexed) {
          total += ((line.xp ?? 0) * counted(index)).round();
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, line) in lines.indexed)
              _line(context, line, counted(index)),
            const Divider(height: 24.0),
            _total(context, total),
          ],
        );
      },
    );
  }

  Widget _line(BuildContext context, _Line line, double counted) {
    final theme = Theme.of(context);
    final xp = line.xp;
    final color = xp == null || xp == 0
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurface;
    final style = theme.textTheme.titleMedium?.copyWith(color: color);
    // Its place is held from the start, so nothing moves as the lines come.
    final shown = xp == null ? 1.0 : (counted * 4).clamp(0.0, 1.0);
    return Opacity(
      opacity: shown,
      alwaysIncludeSemantics: true,
      child: MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4.0),
          child: Row(
            spacing: 12.0,
            children: [
              Icon(line.icon, color: color),
              Expanded(child: Text(line.label, style: style)),
              if (xp != null)
                Text(
                  _signed((xp * counted).round()),
                  // Screen readers get the figure, not the counting.
                  semanticsLabel: _signed(xp),
                  style: style?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: xp > 0 ? theme.pangea.gold : color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _total(BuildContext context, int total) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final xp = widget.xp;
    if (xp == null) {
      return widget.loading
          ? const SizedBox(
              height: 32.0,
              child: Center(child: LinearProgressIndicator()),
            )
          : const SizedBox.shrink();
    }
    final missionGain = xp.missionGain;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 4.0,
      children: [
        Text(
          l10n.practiceXpOfPossible(total, xp.possible),
          semanticsLabel: l10n.practiceXpOfPossible(xp.counted, xp.possible),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            color: theme.pangea.gold,
            fontWeight: FontWeight.bold,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (missionGain != null)
          Text(
            l10n.xpGainedTowardCanDo(_signed(missionGain), CanDoTerm.singular),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
