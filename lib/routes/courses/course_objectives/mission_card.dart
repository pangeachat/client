import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/features/quests/mission_due_date.dart';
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

  /// Brings the world map to the Mission's pinned activities (a fade, never
  /// a pan or zoom: org course-view doc); null hides Focus.
  final VoidCallback? onFocus;

  /// The Mission's city is not open to the learner yet (org quests doc,
  /// "Progression"): the card says so over the activities, with [opensLine],
  /// and [onEnterEarly], when entering a closed city at a cost is on, offers
  /// the way in.
  final bool closed;

  /// When the city opens: its date on a dated course, or the Mission before
  /// it on an undated one.
  final String? opensLine;
  final VoidCallback? onEnterEarly;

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
    this.onFocus,
    this.closed = false,
    this.opensLine,
    this.onEnterEarly,
    this.onDetails,
    this.activities,
    this.languageTargetId,
    this.loading = false,
    this.showNoteToggle = true,
    this.singleLineStatement = false,
    this.starsEarned,
    this.starsTotal,
    super.key,
  });

  /// How many of the course's Can-Dos the learner has finished, and how many
  /// there are: the summary dialog's last line.
  final int? starsEarned;
  final int? starsTotal;

  /// Whether More, which opens the teacher's note, is offered. Off in the
  /// collapsed course bar, where a press anywhere opens the course.
  final bool showNoteToggle;

  /// Keeps the statement to one line, cut with an ellipsis: for the low
  /// panel and the collapsed bar, whose fixed height hid the XP bar under a
  /// statement that wrapped.
  final bool singleLineStatement;

  /// How much taller the Can-Do's line is at the device's text size, for a
  /// surface that states the card's height before laying it out.
  static double statementTextGrowth(BuildContext context) =>
      _MissionLink.textGrowth(context);

  @override
  Widget build(BuildContext context) {
    final pacing = group.pacing;
    final progress = this.progress;
    // On the open page the statement, its dates and the bar are one button
    // that opens the Can-Do's summary; nothing inside it is pressed alone.
    final oneBlock = showNoteToggle && progress != null && !loading;
    final Widget lines = Column(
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
              leadsLine: true,
              singleLine: singleLineStatement,
              onTap: oneBlock ? null : onDetails,
            ),
          ),
          dueAt: pacing?.dueAt,
          startAt: pacing?.startAt,
          timeZone: pacing?.timeZone,
          note: pacing?.note,
          showNoteToggle: showNoteToggle && !oneBlock,
          singleLine: singleLineStatement,
        ),
        _MissionXpMeter(
          canDoId: group.objective.id,
          progress: progress,
          onDetails: onDetails,
          interactive: !oneBlock,
        ),
      ],
    );
    final header = oneBlock
        ? _MissionSummaryButton(
            group: group,
            progress: progress,
            onDetails: onDetails,
            starsEarned: starsEarned,
            starsTotal: starsTotal,
            child: lines,
          )
        : lines;
    final activities = this.activities;
    final city = pacing?.city?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Not on the low panel or the collapsed bar, whose fixed height holds
        // the statement's line and the bar.
        if (city != null && !singleLineStatement)
          _MissionCityLine(city: city, closed: closed, onFocus: onFocus),
        // While progress loads, the whole header is one shimmering block over
        // itself, drawn invisibly at its real size, so nothing jumps when it
        // lands.
        if (loading) ProgressShimmer(child: header) else header,
        if (closed && !singleLineStatement)
          _MissionClosedLine(opensLine: opensLine, onEnterEarly: onEnterEarly),
        if (activities != null) ...[const SizedBox(height: 8.0), activities],
      ],
    );
  }
}

/// The Can-Do's line, its statement and then the dates it runs, with the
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
    this.showNoteToggle = true,
    this.singleLine = false,
  });

  /// Whether More, which opens the note, is offered. Off where the card is
  /// shown and not worked, as in the collapsed course bar.
  final bool showNoteToggle;

  /// The statement and its dates share one line and nothing wraps: for the
  /// low panel and collapsed bar, whose fixed height holds one line.
  final bool singleLine;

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
          child: widget.singleLine
              ? LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      Expanded(child: widget.statement),
                      if (dueAt != null) ...[
                        const SizedBox(width: 8.0),
                        // Never more than half the line: at a large text
                        // size a long date range took all of it and left
                        // the statement no room. The dates cut with an
                        // ellipsis first.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth / 2,
                          ),
                          child: MissionDueChip(
                            dueAt: dueAt,
                            startAt: widget.startAt,
                            timeZone: widget.timeZone,
                            plain: true,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runAlignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8.0,
                  runSpacing: 4.0,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: widget.statement),
                        // More follows the statement's last word.
                        if (hasNote && widget.showNoteToggle)
                          // Merged, so the button itself says whether the note is
                          // open.
                          MergeSemantics(
                            child: Semantics(
                              expanded: _open,
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: theme.colorScheme.primary,
                                ),
                                onPressed: () => setState(() => _open = !_open),
                                child: Text(l10n.details),
                              ),
                            ),
                          ),
                      ],
                    ),
                    // The dates close the line, at its far end.
                    if (dueAt != null)
                      MissionDueChip(
                        dueAt: dueAt,
                        startAt: widget.startAt,
                        timeZone: widget.timeZone,
                        plain: true,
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

  /// Off where the bar is part of a larger button.
  final bool interactive;

  const _MissionXpMeter({
    required this.canDoId,
    required this.progress,
    required this.onDetails,
    this.interactive = true,
  });

  void _showXpDialog(BuildContext context, MissionProgress progress) {
    final onDetails = this.onDetails;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        // Sized to the card, so a press beside it reaches the barrier and
        // closes the dialog.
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
    if (progress == null || !interactive) return drawing;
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

/// The Can-Do's statement, dates and bar as one button, which opens the
/// Can-Do's summary: its statement, dates, the teacher's note, the bar and
/// its XP by kind, with the way on to the Can-Do's own page.
class _MissionSummaryButton extends StatelessWidget {
  final QuestObjectiveGroup group;
  final MissionProgress progress;
  final VoidCallback? onDetails;
  final int? starsEarned;
  final int? starsTotal;
  final Widget child;

  const _MissionSummaryButton({
    required this.group,
    required this.progress,
    required this.onDetails,
    required this.starsEarned,
    required this.starsTotal,
    required this.child,
  });

  /// How far the hover wash reaches past the lines, which keep their place.
  static const double _bleed = 8.0;

  void _open(BuildContext context) {
    final onDetails = this.onDetails;
    final pacing = group.pacing;
    final dueAt = pacing?.dueAt;
    final note = pacing?.note;
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final palette = MissionRingPalette.of(dialogContext);
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          // Sized to the card, so a press beside it reaches the barrier and
          // closes the dialog.
          child: SingleChildScrollView(
            // Named for a screen reader, which announced a dialog with no
            // name.
            child: Semantics(
              namesRoute: true,
              label: group.objective.objective,
              container: true,
              child: MissionXpKindsCard(
                canDoId: group.objective.id,
                progress: progress,
                width: MissionXpKindsCard.dialogWidth,
                onClose: () => Navigator.of(dialogContext).pop(),
                onOpenCanDo: onDetails == null
                    ? null
                    : () {
                        Navigator.of(dialogContext).pop();
                        onDetails();
                      },
                title: TranslatingTitle(
                  group.objective.objective,
                  translating: group.translating,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                starsEarned: starsEarned,
                starsTotal: starsTotal,
                lead: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (note != null && note.isNotEmpty) ...[
                      MissionNoteLine(note: note, full: true),
                      const SizedBox(height: 8.0),
                    ],
                    if (dueAt != null) ...[
                      Text.rich(
                        TextSpan(
                          children: [
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 4.0,
                                ),
                                child: Icon(
                                  Icons.event,
                                  size: 14.0,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                            TextSpan(
                              text: missionDueLabelFull(
                                dialogContext,
                                dueAt,
                                pacing?.timeZone,
                                startAt: pacing?.startAt,
                              ),
                            ),
                          ],
                        ),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10.0),
                    ],
                    MissionXpBar(
                      trackColor: palette.track,
                      fraction: palette.fractionFor(progress),
                      color: palette.conversation,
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

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = [
      group.objective.objective,
      // The lines under the button are hidden from a screen reader, so the
      // button says what the statement's own label would.
      if (group.translating) l10n.translatingLabel,
      if (progress.satisfied) l10n.activityCompleted,
      l10n.xpOfThresholdTowardCanDo(
        progress.xp,
        progress.threshold,
        CanDoTerm.singular,
      ),
    ].join(', ');
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -_bleed,
          right: -_bleed,
          top: 0,
          bottom: 0,
          child: FocusRingTapTarget(
            onTap: () => _open(context),
            label: label,
            hoverColor: scheme.onSurface.withAlpha(20),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12.0)),
            ),
            child: const SizedBox.expand(),
          ),
        ),
        IgnorePointer(child: ExcludeSemantics(child: child)),
      ],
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
  final bool singleLine;
  final VoidCallback? onTap;

  const _MissionLink({
    required this.statement,
    required this.translating,
    required this.leadsLine,
    required this.onTap,
    this.singleLine = false,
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
        maxLines: singleLine ? 1 : null,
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

/// The Mission's city (org quests doc, "A course is a trip"), a lock marking
/// one not yet open, with Focus beside it: the map fades to the Mission's
/// pinned activities, never pans or zooms (org course-view doc).
class _MissionCityLine extends StatelessWidget {
  final String city;
  final bool closed;
  final VoidCallback? onFocus;
  const _MissionCityLine({
    required this.city,
    required this.closed,
    required this.onFocus,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onFocus = this.onFocus;
    return Row(
      spacing: 2.0,
      children: [
        Flexible(
          child: Text(
            city.toUpperCase(),
            semanticsLabel: city,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
            ),
          ),
        ),
        if (closed)
          Icon(Icons.lock_outline, size: 14.0, color: scheme.onSurfaceVariant),
        if (onFocus != null)
          IconButton(
            tooltip: L10n.of(context).focusMission(CanDoTerm.singular),
            icon: const Icon(Icons.my_location, size: 18.0),
            visualDensity: VisualDensity.compact,
            onPressed: onFocus,
          ),
      ],
    );
  }
}

/// Over a closed city's activities: that it is not yet open, when it opens,
/// and the way in early when that is on.
class _MissionClosedLine extends StatelessWidget {
  final String? opensLine;
  final VoidCallback? onEnterEarly;
  const _MissionClosedLine({
    required this.opensLine,
    required this.onEnterEarly,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8.0),
      child: Row(
        spacing: 8.0,
        children: [
          // The words beside it say the same.
          ExcludeSemantics(
            child: Icon(
              Icons.lock_outline,
              size: 16.0,
              color: scheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Text(
              [l10n.missionNotYetOpen, ?opensLine].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (onEnterEarly case final onEnterEarly?)
            TextButton(
              onPressed: onEnterEarly,
              child: Text(l10n.enterCityEarly),
            ),
        ],
      ),
    );
  }
}
