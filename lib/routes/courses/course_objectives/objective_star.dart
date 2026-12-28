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

  /// REVIEW MOCK-UP: joins the selected star to the progress bar under the
  /// row with a block of the bar's own track colour.
  final bool connector;

  /// How far below the row the progress bar's track starts.
  static const double connectorDrop = 16.0;
  static const double connectorWidth = 1.0;

  const ObjectiveStar({
    required this.item,
    required this.count,
    required this.onTap,
    this.connector = false,
    super.key,
  });

  static const double size = 30.0;
  static const double completeSize = 34.0;
  static const double selectedSize = 38.0;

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
    final scheme = Theme.of(context).colorScheme;
    // REVIEW MOCK-UP: a star on its way fills toward gold with its XP, but
    // only halfway, so finishing it still pops.
    final theme = Theme.of(context);
    final xp = item.xp;
    final progress = xp == null || xp.threshold <= 0
        ? 0.0
        : (xp.xp / xp.threshold).clamp(0.0, 1.0);
    final partial =
        !item.selected &&
        item.state != ObjectiveStarState.complete &&
        progress > 0.0;
    Widget star = partial
        ? RoundedMark(
            shape: RoundedMarkShape.star,
            size: size,
            fill: Color.lerp(
              theme.colorScheme.outlineVariant,
              theme.pangea.goldFixedDim,
              0.5 * progress,
            )!,
            edge: Color.lerp(
              theme.colorScheme.outline,
              theme.pangea.goldGraphic,
              0.5 * progress,
            )!,
          )
        : item.selected
        ? RoundedMark(
            shape: RoundedMarkShape.star,
            size: selectedSize,
            fill: scheme.primaryContainer,
            edge: scheme.primary,
          )
        : RoundedMark.star(
            context,
            lit: item.state == ObjectiveStarState.complete,
            // REVIEW MOCK-UP: a finished star is a little larger.
            size: item.state == ObjectiveStarState.complete
                ? completeSize
                : size,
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
    // One slot size for every star, so the row holds still as the pick moves.
    // Only the drawing is hidden from assistive tech: the tap target's focus
    // and tap merge into the one named node.
    final slot = ExcludeSemantics(
      child: SizedBox(
        width: ObjectiveStarRow.slotWidth,
        height: ObjectiveStarRow.slotHeight,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (connector && item.selected)
              Positioned(
                left: (ObjectiveStarRow.slotWidth - connectorWidth) / 2.0,
                width: connectorWidth,
                top: ObjectiveStarRow.slotHeight / 2.0,
                bottom: -connectorDrop,
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.primary.withValues(
                    alpha: 0.0,
                  ), // REVIEW: was 0.4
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
