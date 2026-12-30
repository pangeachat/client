import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// One Mission's star: gold once it is complete in the course, light grey
/// until then, and larger in the brand purple while it is on show, complete or
/// not. Its place in the course, its state, its XP and its statement are in
/// its accessible name, so colour is never the only carrier.
class ObjectiveStar extends StatelessWidget {
  final ObjectiveStarData item;

  /// How many Missions the course has.
  final int count;
  final VoidCallback? onTap;

  const ObjectiveStar({
    required this.item,
    required this.count,
    required this.onTap,
    super.key,
  });

  static const double size = 30.0;

  /// A finished star is a little larger.
  static const double completeSize = 34.0;

  /// How large [item]'s star is drawn: a finished one a little larger than
  /// the rest. The one on show keeps its size and gains a ring.
  static double drawnSize(ObjectiveStarData item) =>
      item.state == ObjectiveStarState.complete ? completeSize : size;

  /// How far toward gold a star with all but the last of its XP has gone.
  static const double _partialGoldShare = 0.5;

  /// The accessible name: where the Mission stands, then its statement.
  static String semanticsLabel(ObjectiveStarData item, int count, L10n l10n) {
    final complete = item.state == ObjectiveStarState.complete;
    final xp = item.xp;
    final status = [
      switch (item.state) {
        ObjectiveStarState.complete => l10n.canDoCircleComplete(
          CanDoTerm.singular,
          item.index,
        ),
        ObjectiveStarState.current => l10n.canDoCircleUpNext(
          CanDoTerm.singular,
          item.index,
        ),
        ObjectiveStarState.later when item.closed => l10n.objectiveCircleClosed(
          CanDoTerm.singular,
          item.index,
        ),
        ObjectiveStarState.later => l10n.canDoNofM(
          CanDoTerm.singular,
          item.index,
          count,
        ),
      },
      if (item.loading)
        l10n.loadingPleaseWait
      else if (xp != null && !complete)
        l10n.xpOfThresholdTowardCanDo(xp.xp, xp.threshold, CanDoTerm.singular),
      if (item.classLocation) l10n.classLocation,
      if (item.pinged) l10n.pingedLabel,
    ].join(', ');
    return [
      '$status: ${item.statement}',
      if (item.translating) l10n.translatingLabel,
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // A star on its way fills toward gold with its XP, but only halfway, so
    // finishing it still pops.
    final xp = item.xp;
    final progress = xp == null || xp.threshold <= 0
        ? 0.0
        : (xp.xp / xp.threshold).clamp(0.0, 1.0);
    final partial = item.state != ObjectiveStarState.complete && progress > 0.0;
    Widget star = partial
        ? RoundedMark(
            shape: RoundedMarkShape.star,
            size: drawnSize(item),
            fill: Color.lerp(
              scheme.outlineVariant,
              theme.pangea.goldFixedDim,
              _partialGoldShare * progress,
            )!,
            edge: Color.lerp(
              scheme.outline,
              theme.pangea.goldGraphic,
              _partialGoldShare * progress,
            )!,
          )
        : RoundedMark.star(
            context,
            lit: item.state == ObjectiveStarState.complete,
            size: drawnSize(item),
          );
    if (item.loading) {
      // Neither gold nor grey until the progress is in, so nothing reads as
      // incomplete and then jumps (#9559).
      star = Shimmer.fromColors(
        baseColor: scheme.surfaceContainerHigh,
        highlightColor: scheme.surfaceContainerHighest,
        child: star,
      );
    }
    if (item.closed && item.state == ObjectiveStarState.later) {
      // A city not yet open is faded; its name says so too, so the fade is
      // never the only carrier.
      star = Opacity(opacity: 0.45, child: star);
    }
    // One slot size for every star, so the row holds still as the pick moves.
    // Only the drawing is hidden from assistive tech: the tap target's focus
    // and tap merge into the one named node.
    final slot = ExcludeSemantics(
      child: SizedBox(
        width: ObjectiveStarRow.slotWidth,
        height: ObjectiveStarRow.slotHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // The pick is a ring around the star, so the star keeps the
            // colour that says how far along it is.
            if (item.selected)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.primary, width: 3.0),
                  ),
                ),
              ),
            star,
            // Inside the slot: the row's scroll view clips what sticks out.
            if (item.pinged)
              const PositionedDirectional(
                top: 2.0,
                end: 0,
                child: CoursePingBadge(size: 16.0),
              ),
          ],
        ),
      ),
    );
    return MergeSemantics(
      child: Semantics(
        label: semanticsLabel(item, count, L10n.of(context)),
        selected: item.selected,
        button: onTap != null,
        child: Tooltip(
          message: item.statement,
          excludeFromSemantics: true,
          child: onTap == null
              ? slot
              : FocusRingTapTarget(
                  onTap: onTap!,
                  shape: const CircleBorder(),
                  child: slot,
                ),
        ),
      ),
    );
  }
}
