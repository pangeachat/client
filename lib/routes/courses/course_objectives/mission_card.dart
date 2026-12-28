import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_play_button.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/routes/courses/course_objectives/progress_shimmer.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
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
    final l10n = L10n.of(context);
    final satisfied = progress?.satisfied ?? false;
    final wordCount = group.lemmas.length;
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
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatementAndNote(
          objectiveId: group.objective.id,
          statement: statement,
          onPrevious: onPrevious,
          onNext: onNext,
          dueAt: dueAt,
          timeZone: group.pacing?.timeZone,
          note: note,
        ),
        const SizedBox(height: 4.0),
        if (otherLanguageName != null)
          _SwitchLanguageLine(
            language: otherLanguageName!,
            onTap: onSwitchLanguage,
          )
        else
          _MissionXpMeter(
            progress: progress,
            // With no progress to tell, the bar would be a link with no name;
            // the statement still opens the page.
            onTap: progress == null ? null : onDetails,
          ),
      ],
    );

    final activities = this.activities;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // While progress loads, the whole header is one shimmering block over
        // itself, drawn invisibly at its real size, so nothing jumps when it
        // lands.
        if (loading) ProgressShimmer(child: header) else header,
        const SizedBox(height: 12.0),
        Row(
          spacing: 14.0,
          children: [
            Expanded(
              child: PulsingGlow(
                enabled: onPlay != null && !satisfied,
                continuous: true,
                borderRadius: MissionPlayButton.radius,
                child: MissionPlayButton(
                  onPressed: onPlay,
                  action: playLabel,
                  target: playTarget,
                ),
              ),
            ),
            if (onPractice case final onPractice?)
              Expanded(
                child: BoldTonalButton(
                  icon: MissionRingPalette.practiceIcon,
                  label: l10n.practice,
                  semanticsLabel:
                      '${l10n.practice}, ${l10n.wordCount(wordCount)}',
                  height: MissionPlayButton.height,
                  expand: true,
                  onPressed: onPractice,
                ),
              ),
          ],
        ),
        if (activities != null) ...[const SizedBox(height: 8.0), activities],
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
  final String? timeZone;
  final String? note;

  const _StatementAndNote({
    required this.objectiveId,
    required this.statement,
    required this.onPrevious,
    required this.onNext,
    required this.dueAt,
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
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final note = widget.note;
    final hasNote = note != null && note.isNotEmpty;
    final dueAt = widget.dueAt;
    final titled = !hasNote
        ? widget.statement
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(child: widget.statement),
              Semantics(
                expanded: _open,
                child: IconButton(
                  tooltip: l10n.details,
                  visualDensity: VisualDensity.compact,
                  iconSize: 18.0,
                  isSelected: _open,
                  color: _open
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  icon: const Icon(Icons.notes),
                  onPressed: () => setState(() => _open = !_open),
                ),
              ),
            ],
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onPrevious == null && widget.onNext == null)
          titled
        else
          Row(
            children: [
              _StepArrow(
                shape: RoundedMarkShape.back,
                label: l10n.previous,
                onTap: widget.onPrevious,
              ),
              Expanded(child: titled),
              _StepArrow(
                shape: RoundedMarkShape.forward,
                label: l10n.next,
                onTap: widget.onNext,
              ),
            ],
          ),
        if (dueAt != null) ...[
          const SizedBox(height: 4.0),
          Center(
            child: MissionDueChip(dueAt: dueAt, timeZone: widget.timeZone),
          ),
        ],
        if (hasNote && _open) ...[
          const SizedBox(height: 6.0),
          MissionNoteLine(note: note, centered: true),
        ],
      ],
    );
  }
}

/// One of the arrows beside the statement: a filled triangle cut like the
/// stars, dimmed at the end of the course it can't step past.
class _StepArrow extends StatelessWidget {
  final RoundedMarkShape shape;
  final String label;
  final VoidCallback? onTap;

  const _StepArrow({
    required this.shape,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: label,
      onPressed: onTap,
      icon: Opacity(
        opacity: onTap == null ? 0.38 : 1.0,
        child: RoundedMark(
          shape: shape,
          size: 24.0,
          fill: scheme.secondaryContainer,
          edge: scheme.primary,
        ),
      ),
    );
  }
}

/// The Mission's XP bar with its numbers a hover or long press away, opening
/// the Mission's detail page when [onTap] is set.
class _MissionXpMeter extends StatelessWidget {
  final MissionProgress? progress;
  final VoidCallback? onTap;

  const _MissionXpMeter({required this.progress, required this.onTap});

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
          message: lines.join('\n'),
          excludeFromSemantics: true,
          child: onTap == null
              ? drawing
              : FocusRingTapTarget(
                  onTap: onTap!,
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
    return Center(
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
        textAlign: TextAlign.center,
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
