import 'dart:math';

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/routes/courses/course_objectives/progress_shimmer.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The course page's Mission card (#9420, #9559), under the row of stars and
/// part of the page rather than a box on it. Read top to bottom:
///
/// 1. **Which Mission**: its can-do statement, a link to the Mission's detail
///    page, between the arrows that step to the Missions beside it, then the
///    teacher's due date and note for it.
/// 2. **How far along**: one bar, conversation XP then practice XP. Its
///    numbers are in its tooltip, and a tap opens the detail page.
/// 3. **What to do**: Conversation, the one solid, pulsing button, and
///    Practice, sharing the width.
/// 4. **The activities**, whose first card is the one Conversation opens.
class MissionCard extends StatelessWidget {
  final QuestObjectiveGroup group;

  /// Step to the Mission before or after this one; null at that end of the
  /// course, which dims its arrow. With neither, no arrows are drawn.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// The Mission's XP over its threshold and by source; null before progress
  /// resolves (or in a preview), which draws an empty bar.
  final MissionProgress? progress;

  /// Null draws Conversation disabled (no activity to open).
  final VoidCallback? onPlay;

  /// What Conversation does: "Next activity", "Continue activity" or "Play
  /// again", for its tooltip and accessible name.
  final String playLabel;

  /// The name of the activity Conversation opens, for its tooltip and accessible name.
  final String? playTarget;

  /// Drills the Mission's words; null hides Practice — a course in the
  /// learner's base language, whose words aren't a language they're
  /// learning (#9559).
  final VoidCallback? onPractice;

  /// Opens the Mission's detail page from its can-do and its bar; null
  /// leaves them plain (a preview has no progress to drill into).
  final VoidCallback? onDetails;

  /// The Mission's activity row, under the buttons; null draws none.
  final Widget? activities;

  /// The course's language when it isn't the learner's current one (#9559):
  /// its progress counts only in that language, so the bar gives way
  /// to [onSwitchLanguage]'s line. Null in the learner's language.
  final String? otherLanguageName;

  /// Offers the switch to [otherLanguageName]; null when the learner can't
  /// switch to it (their base language), which leaves the space empty.
  final VoidCallback? onSwitchLanguage;

  /// Where the language-switch popup anchors: the Mission's statement.
  final String? languageTargetId;

  /// The learner's progress is on its way (a joined course whose resolution
  /// or XP read hasn't landed): the header from its can-do to its bar
  /// shimmers instead of drawing numbers that would then jump (#9559).
  final bool loading;

  const MissionCard({
    required this.group,
    this.onPrevious,
    this.onNext,
    required this.progress,
    required this.onPlay,
    required this.playLabel,
    required this.onPractice,
    this.playTarget,
    this.onDetails,
    this.activities,
    this.otherLanguageName,
    this.onSwitchLanguage,
    this.languageTargetId,
    this.loading = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final dueAt = group.pacing?.dueAt;
    final note = group.pacing?.note;

    final statement = _LanguageAnchor(
      targetId: languageTargetId,
      child: _MissionLink(
        statement: group.objective.objective,
        translating: group.translating,
        onTap: onDetails,
      ),
    );
    final headerColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // REVIEW MOCK-UP: the progress bar sits below the name and dates.
        if (otherLanguageName != null)
          _SwitchLanguageLine(
            language: otherLanguageName!,
            onTap: onSwitchLanguage,
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0),
          child: _StatementAndNote(
            objectiveId: group.objective.id,
            statement: statement,
            onPrevious: onPrevious,
            onNext: onNext,
            dueAt: dueAt,
            startAt: group.pacing?.startAt,
            timeZone: group.pacing?.timeZone,
            note: note,
          ),
        ),
        if (otherLanguageName == null)
          _MissionXpMeter(
            canDoId: group.objective.id,
            progress: progress,
            // With no progress to tell, the bar would be a link with no name;
            // the statement still opens the page.
            onTap: progress == null ? null : onDetails,
          ),
      ],
    );

    // REVIEW MOCK-UP: a block of the bar's track colour runs from the bar
    // down through the Can-Do's line and fades out, so the line reads as
    // belonging to the bar (and, through the star's connector, to the star).
    final trackColor = Theme.of(
      context,
    ).colorScheme.primary.withValues(alpha: 0.0); // REVIEW: was 0.18
    final header = headerColumn;

    final activities = this.activities;
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // While progress loads, the whole header is one shimmering block over
        // itself, drawn invisibly at its real size, so nothing jumps when it
        // lands.
        if (loading) ProgressShimmer(child: header) else header,
        // REVIEW MOCK-UP: Conversation and Practice moved into the activity
        // row: Practice is its first card, and one card pulses.
        if (activities != null) ...[const SizedBox(height: 8.0), activities],
      ],
    );
    if (otherLanguageName != null) return card;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          // From the middle of the bar (its tap padding, then half its
          // height) through the Can-Do's line and on behind the top of the
          // activity cards, the same size whether or not the note is open.
          top: 8.0 + MissionXpBar.height / 2.0,
          height:
              MissionXpBar.height / 2.0 +
              8.0 +
              4.0 +
              MissionCardSkeleton.statementRowHeight +
              (activities == null ? 0.0 : 96.0),
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [trackColor, trackColor.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ),
        ),
        card,
      ],
    );
  }
}

/// The statement between its arrows, the teacher's due date, and the note
/// behind a small icon beside the statement: most notes restate the Can-Do,
/// so the note takes a line only when the learner asks for it. The full
/// course plan shows every note.
class _StatementAndNote extends StatefulWidget {
  final String objectiveId;
  final Widget statement;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final DateTime? dueAt;
  final DateTime? startAt;
  final String? timeZone;
  final String? note;

  const _StatementAndNote({
    required this.objectiveId,
    required this.statement,
    required this.onPrevious,
    required this.onNext,
    required this.dueAt,
    this.startAt,
    required this.timeZone,
    required this.note,
  });

  @override
  State<_StatementAndNote> createState() => _StatementAndNoteState();
}

class _StatementAndNoteState extends State<_StatementAndNote> {
  bool _open = false;

  @override
  void didUpdateWidget(_StatementAndNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another Can-Do's note starts closed. Not a key on the id: that would
    // rebuild the arrows and drop the keyboard focus from the one pressed.
    if (oldWidget.objectiveId != widget.objectiveId) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = widget.note;
    final hasNote = note != null && note.isNotEmpty;
    final dueAt = widget.dueAt;
    // REVIEW MOCK-UP: no side arrows (the stars step between Can-Dos); the
    // name starts at the section's edge, with its note icon after it and the
    // date at the end of the same line.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The name keeps one line for as long as it can: when it and the
        // note icon and date do not fit together, those two drop to the next
        // line before the name wraps.
        // The row keeps one height with or without the note icon, the
        // height the loading placeholder holds for it.
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: MissionCardSkeleton.statementRowHeight,
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            runAlignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8.0,
            runSpacing: 4.0,
            children: [
              // The dates lead, then the name.
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dueAt != null) ...[
                    MissionDueChip(
                      dueAt: dueAt,
                      startAt: widget.startAt,
                      timeZone: widget.timeZone,
                      plain: true,
                    ),
                    Container(
                      width: 1.0,
                      height: 16.0,
                      margin: const EdgeInsets.symmetric(horizontal: 8.0),
                      color: theme.colorScheme.onSurface,
                    ),
                  ],
                  Flexible(child: widget.statement),
                ],
              ),
              if (hasNote)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasNote)
                      TextButton(
                        // REVIEW MOCK-UP: a plain word (English only until
                        // settled).
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: theme.colorScheme.onSurface,
                        ),
                        onPressed: () => setState(() => _open = !_open),
                        child: Text(_open ? 'Less' : 'More'),
                      ),
                  ],
                ),
            ],
          ),
        ),
        // REVIEW MOCK-UP: the note grows open and shrinks closed.
        if (hasNote)
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6.0),
                      child: MissionNoteLine(note: note),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
      ],
    );
  }
}

/// The Mission's XP bar with its numbers a hover or long press away, opening
/// the Mission's detail page when [onTap] is set.
class _MissionXpMeter extends StatelessWidget {
  final MissionProgress? progress;
  final VoidCallback? onTap;

  final String canDoId;

  const _MissionXpMeter({
    required this.canDoId,
    required this.progress,
    required this.onTap,
  });

  void _showXpDialog(BuildContext context, MissionProgress progress) {
    final onDetails = onTap;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: Center(
          child: _XpKindsCard(
            canDoId: canDoId,
            progress: progress,
            width: 320.0,
            onClose: () => Navigator.of(dialogContext).pop(),
            onOpenCanDo: onDetails == null
                ? null
                : () {
                    Navigator.of(dialogContext).pop();
                    onDetails();
                  },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final palette = MissionRingPalette.of(context);
    final progress = this.progress;
    final lines = [
      if (progress != null) ...[
        if (progress.satisfied) l10n.activityCompleted,
        l10n.xpFromConversation(
          numbers.format(progress.breakdown.conversation),
        ),
        l10n.xpFromPractice(numbers.format(progress.breakdown.practice)),
        l10n.xpOfThresholdTowardCanDo(
          progress.xp,
          progress.threshold,
          CanDoTerm.singular,
        ),
      ],
    ];
    final bar = Padding(
      // Room for a finger around a thin bar.
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: MissionXpBar(
        trackColor: palette.track,
        segments: palette.segmentsFor(progress),
      ),
    );
    // Only the drawing is hidden from assistive tech: the tap target's focus
    // and tap merge into the one named node.
    final drawing = ExcludeSemantics(child: bar);
    return MergeSemantics(
      child: Semantics(
        label: lines.isEmpty ? null : lines.join(', '),
        link: onTap != null,
        child: Tooltip(
          // REVIEW MOCK-UP: a card of the Can-Do's XP by kind, as the teacher
          // dashboard shows it, in place of a plain text tooltip.
          message: progress == null ? lines.join('\n') : null,
          richMessage: progress == null
              ? null
              : WidgetSpan(
                  child: _XpKindsCard(canDoId: canDoId, progress: progress),
                ),
          decoration: progress == null
              ? null
              : const BoxDecoration(color: Colors.transparent),
          padding: progress == null ? null : EdgeInsets.zero,
          waitDuration: const Duration(milliseconds: 250),
          excludeFromSemantics: true,
          child: progress == null
              ? drawing
              : FocusRingTapTarget(
                  // REVIEW MOCK-UP: a tap opens the same XP card as a dialog,
                  // which carries the way on to the Can-Do's own page.
                  onTap: () => _showXpDialog(context, progress),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12.0)),
                  ),
                  child: drawing,
                ),
        ),
      ),
    );
  }
}

/// Registers [child] as the language popup's anchor at [targetId] (#9559);
/// [child] alone when there is no popup to anchor.
class _LanguageAnchor extends StatelessWidget {
  final String? targetId;
  final Widget child;

  const _LanguageAnchor({required this.targetId, required this.child});

  @override
  Widget build(BuildContext context) {
    final id = targetId;
    if (id == null) return child;
    final target = MatrixState.pAnyState.layerLinkAndKey(id);
    return CompositedTransformTarget(
      link: target.link,
      child: KeyedSubtree(key: target.key, child: child),
    );
  }
}

/// Where a course in another language's Mission progress would be (#9559):
/// the progress counts only in that language, so this offers the switch —
/// or, for the learner's base language, which can't be switched to, says
/// why the progress isn't shown. Muted, so it reads as a note rather than as
/// the card's action.
class _SwitchLanguageLine extends StatelessWidget {
  final String language;
  final VoidCallback? onTap;

  const _SwitchLanguageLine({required this.language, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurfaceVariant;
    // Nothing to switch to (the course is in the learner's base language):
    // say why the progress isn't here, as plain text.
    if (onTap == null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6.0,
        children: [
          Icon(Icons.translate, size: 16.0, color: ink),
          Expanded(
            child: Text(
              L10n.of(
                context,
              ).canDoOtherLanguageNotice(CanDoTerm.singular, language),
              style: theme.textTheme.labelMedium?.copyWith(color: ink),
            ),
          ),
        ],
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        button: true,
        child: FocusRingTapTarget(
          onTap: onTap,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8.0)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6.0,
              children: [
                Icon(Icons.translate, size: 16.0, color: ink),
                Flexible(
                  child: Text(
                    L10n.of(context).switchLanguageChipLabel(language),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                      decorationColor: ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Mission's can-do statement, which opens its detail page: a quiet link
/// with a hover and press wash. Plain text when [onTap] is null.
class _MissionLink extends StatelessWidget {
  final String statement;
  final bool translating;
  final VoidCallback? onTap;

  const _MissionLink({
    required this.statement,
    required this.translating,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 6.0),
      child: TranslatingTitle(
        statement,
        translating: translating,
        textAlign: TextAlign.start,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(height: 1.3),
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      link: true,
      child: FocusRingTapTarget(
        onTap: onTap,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10.0)),
        ),
        child: content,
      ),
    );
  }
}

/// REVIEW MOCK-UP: a Can-Do's XP in the teacher dashboard's eight kinds, in
/// its two groups (English only until settled). The kinds, their order, names
/// and colours are the dashboard's `XP_KINDS`; a use type's kind is its
/// `kindOf`. Each group's rows sum to the share the bar draws for it.
class _XpKindsCard extends StatelessWidget {
  final String canDoId;
  final MissionProgress progress;

  final double width;

  /// Set in the dialog: closes it.
  final VoidCallback? onClose;

  /// Set in the dialog: goes on to the Can-Do's own page.
  final VoidCallback? onOpenCanDo;

  const _XpKindsCard({
    required this.canDoId,
    required this.progress,
    this.width = 280.0,
    this.onClose,
    this.onOpenCanDo,
  });

  static const _speaking = {'corRA', 'incRA'};
  static const _listening = {
    'corWL',
    'incWL',
    'ignWL',
    'corHWL',
    'incHWL',
    'ignHWL',
    'corLA',
    'incLA',
    'hrd',
  };
  static const _grammar = {
    'corM',
    'incM',
    'ignM',
    'corGC',
    'incGC',
    'corGE',
    'incGE',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final totals = QuestObjectivesLoader.sharedProgression.value.totals;
    final cache = MissionXpCache.instance;
    final breakdown = progress.breakdown;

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
      if (_speaking.contains(use.name)) speaking += xp;
      if (_listening.contains(use.name)) listening += xp;
      if (_grammar.contains(use.name)) grammar += xp;
    });
    // Every other exercise and collected words are vocabulary.
    final vocab = max(breakdown.practice - speaking - listening - grammar, 0);

    final label = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurface);
    final muted = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final strong = theme.textTheme.labelLarge?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
    );

    Widget row(Color color, String name, int xp) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.0),
      child: Row(
        children: [
          Container(
            width: 8.0,
            height: 8.0,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8.0),
          Expanded(child: Text(name, style: label)),
          Text(
            numbers.format(xp),
            style: label?.copyWith(
              fontWeight: FontWeight.w600,
              color: xp == 0 ? scheme.onSurfaceVariant : scheme.onSurface,
            ),
          ),
        ],
      ),
    );

    Widget heading(String name, int xp) => Padding(
      padding: const EdgeInsets.only(bottom: 4.0),
      child: Row(
        children: [
          Expanded(child: Text(name, style: strong)),
          Text('${numbers.format(xp)} XP', style: strong),
        ],
      ),
    );

    return Container(
      width: width,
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
          heading('Conversation', breakdown.conversation),
          row(const Color(0xFFC98500), 'Communicative goals', breakdown.goals),
          row(const Color(0xFF3987E5), 'Text messaging', breakdown.chat),
          row(const Color(0xFFD95926), 'Voice messages', voice),
          row(const Color(0xFF199E70), 'Voice/video calls', calls),
          const SizedBox(height: 10.0),
          heading('Practice exercises', breakdown.practice),
          row(const Color(0xFF9085E9), 'Speaking', speaking),
          row(const Color(0xFFD55181), 'Listening', listening),
          row(const Color(0xFF008300), 'Vocab', vocab),
          row(const Color(0xFFE66767), 'Grammar', grammar),
          const SizedBox(height: 10.0),
          Divider(height: 1.0, color: scheme.outlineVariant),
          const SizedBox(height: 8.0),
          Text(
            '${progress.satisfied ? '${L10n.of(context).activityCompleted} · ' : ''}'
            '${L10n.of(context).xpOfThresholdTowardCanDo(progress.xp, progress.threshold, CanDoTerm.singular)}',
            style: muted,
          ),
          if (onClose != null || onOpenCanDo != null) ...[
            const SizedBox(height: 12.0),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8.0,
              children: [
                if (onClose != null)
                  TextButton(
                    onPressed: onClose,
                    child: Text(L10n.of(context).close),
                  ),
                if (onOpenCanDo != null)
                  FilledButton.tonal(
                    onPressed: onOpenCanDo,
                    child: const Text('Open Can-Do page'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
