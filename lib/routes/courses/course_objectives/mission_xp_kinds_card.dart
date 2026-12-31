import 'dart:math';

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';

/// A Can-Do's XP in the teacher dashboard's eight kinds, under its two
/// groups, Conversation and Practice. The kinds, their order and names are
/// the dashboard's `XP_KINDS`, and a use type's kind is its `kindOf`, so a
/// learner and their teacher read the same split. Each group's rows sum to
/// that group's share of the Can-Do's XP. Each row is led by the mark the
/// level page's XP list gives that kind of XP ([ConstructUseTypeEnum.icon],
/// and the goal diamond for a goal met).
///
/// Shown as the course page's progress bar tooltip, and as a dialog with
/// [onClose] and [onOpenCanDo] set.
class MissionXpKindsCard extends StatelessWidget {
  final String canDoId;
  final MissionProgress progress;
  final double width;

  /// Set in the dialog: closes it.
  final VoidCallback? onClose;

  /// Set in the dialog: goes on to the Can-Do's own page.
  final VoidCallback? onOpenCanDo;

  /// Set in the dialog: what leads the card, above its XP by kind.
  final Widget? lead;

  /// Set in the dialog: the Can-Do, in the header.
  final Widget? title;

  /// Set in the dialog: whether the last line also counts the learner's stars
  /// on this Can-Do out of those the course asks for on it.
  final bool showStars;

  const MissionXpKindsCard({
    required this.canDoId,
    required this.progress,
    this.width = tooltipWidth,
    this.onClose,
    this.onOpenCanDo,
    this.lead,
    this.title,
    this.showStars = false,
    super.key,
  });

  static const double tooltipWidth = 280.0;
  static const double dialogWidth = 480.0;

  // The practice use types of each kind; every other one is vocabulary.
  static const Set<ConstructUseTypeEnum> _speakingUses = {
    ConstructUseTypeEnum.corRA,
    ConstructUseTypeEnum.incRA,
  };
  static const Set<ConstructUseTypeEnum> _listeningUses = {
    ConstructUseTypeEnum.corWL,
    ConstructUseTypeEnum.incWL,
    ConstructUseTypeEnum.ignWL,
    ConstructUseTypeEnum.corHWL,
    ConstructUseTypeEnum.incHWL,
    ConstructUseTypeEnum.ignHWL,
    ConstructUseTypeEnum.corLA,
    ConstructUseTypeEnum.incLA,
    ConstructUseTypeEnum.hrd,
  };
  static const Set<ConstructUseTypeEnum> _grammarUses = {
    ConstructUseTypeEnum.corM,
    ConstructUseTypeEnum.incM,
    ConstructUseTypeEnum.ignM,
    ConstructUseTypeEnum.corGC,
    ConstructUseTypeEnum.incGC,
    ConstructUseTypeEnum.corGE,
    ConstructUseTypeEnum.incGE,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final totals = QuestObjectivesLoader.sharedProgression.value.totals;
    final cache = MissionXpCache.instance;
    final breakdown = progress.breakdown;

    // Calls are the part of the spoken XP earned in a call; voice messages
    // are the rest of it.
    final speakingByUse = totals.splitOf(
      canDoId,
      byRoom: cache.speakingXpByUseByRoom,
    );
    final calls = min(
      max(speakingByUse[ConstructUseTypeEnum.pvc] ?? 0, 0),
      max(breakdown.speaking, 0),
    );
    final voice = breakdown.speaking - calls;

    final practiceByUse = totals.splitOf(
      canDoId,
      byRoom: cache.practiceXpByUseByRoom,
      byLemma: cache.practiceXpByUseByLemma,
    );
    var speaking = 0;
    var listening = 0;
    var grammar = 0;
    practiceByUse.forEach((use, xp) {
      if (_speakingUses.contains(use)) speaking += xp;
      if (_listeningUses.contains(use)) listening += xp;
      if (_grammarUses.contains(use)) grammar += xp;
    });
    // Signed: wrong vocabulary answers can net below zero, and the rows add
    // up to the Practice total only if that shows.
    final vocab = breakdown.practice - speaking - listening - grammar;

    final towardCanDo = l10n.xpOfThresholdTowardCanDo(
      progress.xp,
      progress.threshold,
      CanDoTerm.singular,
    );
    return Container(
      constraints: BoxConstraints(maxWidth: width),
      padding: const EdgeInsets.all(14.0),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14.0),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 12.0,
            offset: Offset(0, 4.0),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onClose != null || onOpenCanDo != null) ...[
            // The dialog's header: close at the start, the Can-Do in the
            // middle, and its own page at the end.
            Row(
              children: [
                if (onClose != null)
                  IconButton(
                    onPressed: onClose,
                    tooltip: l10n.close,
                    icon: const Icon(Icons.close, size: 20.0),
                  )
                else
                  const SizedBox(width: 48.0),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    child: title ?? const SizedBox.shrink(),
                  ),
                ),
                if (onOpenCanDo != null)
                  IconButton(
                    onPressed: onOpenCanDo,
                    tooltip: l10n.openCanDoPage(CanDoTerm.singular),
                    icon: const Icon(Icons.open_in_full, size: 20.0),
                  )
                else
                  const SizedBox(width: 48.0),
              ],
            ),
            const SizedBox(height: 6.0),
          ],
          if (lead != null) ...[lead!, const SizedBox(height: 14.0)],
          _GroupHeading(
            name: l10n.missionConversation,
            xp: breakdown.conversation,
          ),
          _KindRow(
            mark: const GoalDiamond(earned: false, size: _KindRow.markSize),
            name: l10n.xpKindGoals,
            xp: breakdown.goals,
          ),
          _KindRow(
            mark: _KindIcon(ConstructUseTypeEnum.wa.icon),
            name: l10n.xpKindTextMessaging,
            xp: breakdown.chat,
          ),
          // Saved progress for a course in another language carries no
          // split of its spoken or practice XP, and the splits the app holds
          // are the current language's, so one total stands for each.
          if (progress.saved)
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.pvm.icon),
              name: l10n.speakingExercisesTooltip,
              xp: breakdown.speaking,
            )
          else ...[
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.pvm.icon),
              name: l10n.xpKindVoiceMessages,
              xp: voice,
            ),
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.pvc.icon),
              name: l10n.xpKindCalls,
              xp: calls,
            ),
          ],
          const SizedBox(height: 10.0),
          _GroupHeading(
            name: l10n.xpKindPracticeExercises,
            xp: breakdown.practice,
          ),
          if (!progress.saved) ...[
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.corRA.icon),
              name: l10n.speakingExercisesTooltip,
              xp: speaking,
            ),
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.corWL.icon),
              name: l10n.listeningExercisesTooltip,
              xp: listening,
            ),
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.corL.icon),
              name: l10n.vocab,
              xp: vocab,
            ),
            _KindRow(
              mark: _KindIcon(ConstructUseTypeEnum.corM.icon),
              name: l10n.grammar,
              xp: grammar,
            ),
          ],
          const SizedBox(height: 10.0),
          Divider(height: 1.0, color: scheme.outlineVariant),
          const SizedBox(height: 8.0),
          // Seen as "13 / 1,000 XP"; read aloud as the sentence the bar
          // itself is named by.
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: towardCanDo,
                  excludeSemantics: true,
                  child: Text(
                    l10n.xpOfThreshold(progress.xp, progress.threshold),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (showStars) ...[
                Text(
                  '${progress.starsEarned} / ${progress.starsAsked}',
                  semanticsLabel: l10n.starsEarnedOfTotal(
                    progress.starsEarned,
                    progress.starsAsked,
                  ),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4.0),
                ExcludeSemantics(
                  child: RoundedMark.star(context, lit: true, size: 16.0),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One of the card's two groups: its name and the XP its rows sum to.
class _GroupHeading extends StatelessWidget {
  final String name;
  final int xp;

  const _GroupHeading({required this.name, required this.xp});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4.0),
      child: Row(
        children: [
          Expanded(child: Text(name, style: style)),
          Text(L10n.of(context).xpAmount(xp), style: style),
        ],
      ),
    );
  }
}

/// A kind's icon, in the icons' usual colour and at the size every row's
/// mark shares.
class _KindIcon extends StatelessWidget {
  final IconData icon;

  const _KindIcon(this.icon);

  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: _KindRow.markSize,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
}

/// One kind of XP: its mark, its name and its amount, muted at zero. The
/// name beside the mark says what it is, so the mark is decoration.
class _KindRow extends StatelessWidget {
  final Widget mark;
  final String name;
  final int xp;

  const _KindRow({required this.mark, required this.name, required this.xp});

  static const double markSize = 16.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurface);
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toLanguageTag(),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.0),
      child: Row(
        children: [
          SizedBox.square(
            dimension: markSize,
            child: ExcludeSemantics(child: Center(child: mark)),
          ),
          const SizedBox(width: 8.0),
          Expanded(child: Text(name, style: style)),
          Text(
            numbers.format(xp),
            style: style?.copyWith(
              fontWeight: FontWeight.w600,
              color: xp == 0 ? scheme.onSurfaceVariant : scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
