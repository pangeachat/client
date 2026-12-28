import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_kinds_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/routes/courses/course_objectives/progress_shimmer.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The course page's Can-Do card (#9420, #9559), under the row of stars and
/// part of the page, not a box on it. Read top to bottom:
///
/// 1. **Which Can-Do**: the dates it runs, then its statement, a link to its
///    detail page, with the teacher's note behind More.
/// 2. **How far along**: one thin bar of its XP. The XP by kind is in the
///    bar's tooltip, and in the dialog a tap opens.
/// 3. **What to do**: the activity row, led by Practice, where one card
///    pulses as the suggested next step.
///
/// The wide layout's collapsed course bar draws the same card with no
/// activity row ([CourseItineraryPeek]).
class MissionCard extends StatelessWidget {
  final QuestObjectiveGroup group;

  /// The Can-Do's XP over its threshold and by source; null before progress
  /// resolves (or in a preview), which draws an empty bar.
  final MissionProgress? progress;

  /// Opens the Can-Do's detail page from its statement and from the XP
  /// dialog; null leaves the statement plain (a preview has no progress to
  /// drill into).
  final VoidCallback? onDetails;

  /// The Can-Do's activity row, under the bar; null draws none.
  final Widget? activities;

  /// Where the language-switch popup anchors: the Can-Do's statement.
  final String? languageTargetId;

  /// The learner's progress is on its way (a joined course whose resolution
  /// or XP read hasn't landed): the header from the statement to the bar
  /// shimmers instead of drawing numbers that would then jump (#9559).
  final bool loading;

  const MissionCard({
    required this.group,
    required this.progress,
    this.onDetails,
    this.activities,
    this.languageTargetId,
    this.loading = false,
    super.key,
  });

  /// How much taller the Can-Do's line is at the device's text size, for a
  /// surface that states the card's height before laying it out.
  static double statementTextGrowth(BuildContext context) =>
      _MissionLink.textGrowth(context);

  @override
  Widget build(BuildContext context) {
    final pacing = group.pacing;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The line starts at the card's own edge, with the stars above it
        // and the bar below.
        _StatementAndNote(
          objectiveId: group.objective.id,
          statement: _LanguageAnchor(
            targetId: languageTargetId,
            child: _MissionLink(
              statement: group.objective.objective,
              translating: group.translating,
              leadsLine: pacing?.dueAt == null,
              onTap: onDetails,
            ),
          ),
          dueAt: pacing?.dueAt,
          startAt: pacing?.startAt,
          timeZone: pacing?.timeZone,
          note: pacing?.note,
        ),
        _MissionXpMeter(
          canDoId: group.objective.id,
          progress: progress,
          onDetails: onDetails,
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
        if (activities != null) ...[const SizedBox(height: 8.0), activities],
      ],
    );
  }
}

/// The Can-Do's line, the dates it runs and then its statement, with the
/// teacher's note behind More at the line's end: most notes restate the
/// Can-Do, so the note takes room only when the learner asks for it. The full
/// course plan shows every note.
class _StatementAndNote extends StatefulWidget {
  final String objectiveId;
  final Widget statement;
  final DateTime? dueAt;
  final DateTime? startAt;
  final String? timeZone;
  final String? note;

  const _StatementAndNote({
    required this.objectiveId,
    required this.statement,
    required this.dueAt,
    required this.startAt,
    required this.timeZone,
    required this.note,
  });

  @override
  State<_StatementAndNote> createState() => _StatementAndNoteState();
}

class _StatementAndNoteState extends State<_StatementAndNote> {
  bool _open = false;

  static const Duration _noteAnimation = Duration(milliseconds: 220);

  @override
  void didUpdateWidget(_StatementAndNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another Can-Do's note starts closed.
    if (oldWidget.objectiveId != widget.objectiveId) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final note = widget.note;
    final hasNote = note != null && note.isNotEmpty;
    final dueAt = widget.dueAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The statement keeps one line for as long as it can: when it and
        // More do not fit together, More drops to the next line before the
        // statement wraps. The line keeps one height with or without More,
        // the height the loading placeholder holds for it.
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
                    // A hairline between the dates and the statement.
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
                // Merged, so the button itself says whether the note is open.
                MergeSemantics(
                  child: Semantics(
                    expanded: _open,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: theme.colorScheme.onSurface,
                      ),
                      onPressed: () => setState(() => _open = !_open),
                      child: Text(_open ? l10n.less : l10n.more),
                    ),
                  ),
                ),
            ],
          ),
        ),
        // The note grows open and shrinks closed.
        if (hasNote)
          ClipRect(
            child: AnimatedSize(
              duration: _noteAnimation,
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

/// The Can-Do's XP bar. Its XP by kind is a hover or long press away, as a
/// card in place of a plain text tooltip, and a tap opens the same card as a
/// dialog, which carries the way on to the Can-Do's detail page when
/// [onDetails] is set.
class _MissionXpMeter extends StatelessWidget {
  final String canDoId;
  final MissionProgress? progress;
  final VoidCallback? onDetails;

  const _MissionXpMeter({
    required this.canDoId,
    required this.progress,
    required this.onDetails,
  });

  void _showXpDialog(BuildContext context, MissionProgress progress) {
    final onDetails = this.onDetails;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: Center(
          child: MissionXpKindsCard(
            canDoId: canDoId,
            progress: progress,
            width: MissionXpKindsCard.dialogWidth,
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
    final palette = MissionRingPalette.of(context);
    final progress = this.progress;
    // Only the drawing is hidden from assistive tech: the tap target's focus
    // and tap merge into the one named node.
    final drawing = ExcludeSemantics(
      child: Padding(
        // Room for a finger around a thin bar.
        padding: const EdgeInsets.symmetric(vertical: 8.0),
        child: MissionXpBar(
          trackColor: palette.track,
          fraction: palette.fractionFor(progress),
          color: palette.conversation,
        ),
      ),
    );
    // With no progress to tell, the bar would be a button with no name.
    if (progress == null) return drawing;
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final label = [
      if (progress.satisfied) l10n.activityCompleted,
      l10n.xpFromConversation(numbers.format(progress.breakdown.conversation)),
      l10n.xpFromPractice(numbers.format(progress.breakdown.practice)),
      l10n.xpOfThresholdTowardCanDo(
        progress.xp,
        progress.threshold,
        CanDoTerm.singular,
      ),
    ].join(', ');
    return MergeSemantics(
      child: Semantics(
        label: label,
        button: true,
        child: Tooltip(
          richMessage: WidgetSpan(
            child: MissionXpKindsCard(canDoId: canDoId, progress: progress),
          ),
          decoration: const BoxDecoration(color: Colors.transparent),
          padding: EdgeInsets.zero,
          waitDuration: const Duration(milliseconds: 250),
          excludeFromSemantics: true,
          child: FocusRingTapTarget(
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

/// The Mission's can-do statement, which opens its detail page: a quiet link
/// with a hover and press wash. Plain text when [onTap] is null.
class _MissionLink extends StatelessWidget {
  final String statement;
  final bool translating;

  /// Whether nothing comes before the statement on its line. Its words then
  /// start at the card's edge, with no room for the hover wash before them.
  final bool leadsLine;
  final VoidCallback? onTap;

  const _MissionLink({
    required this.statement,
    required this.translating,
    required this.leadsLine,
    required this.onTap,
  });

  static const double _washInset = 4.0;
  static const double _verticalInset = 6.0;
  static const double _lineHeight = 1.3;

  static TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(height: _lineHeight);

  /// How much taller than [MissionCardSkeleton.statementRowHeight] one line
  /// of the statement stands at the device's text size.
  static double textGrowth(BuildContext context) {
    final fontSize = _style(context)?.fontSize ?? 16.0;
    final line =
        MediaQuery.textScalerOf(context).scale(fontSize) * _lineHeight +
        2 * _verticalInset;
    return math.max(0.0, line - MissionCardSkeleton.statementRowHeight);
  }

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final content = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        leadsLine ? 0.0 : _washInset,
        _verticalInset,
        _washInset,
        _verticalInset,
      ),
      child: TranslatingTitle(
        statement,
        translating: translating,
        textAlign: TextAlign.start,
        style: _style(context),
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
