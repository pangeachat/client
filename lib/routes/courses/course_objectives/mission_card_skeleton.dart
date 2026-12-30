import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// The course page's Can-Do section while its plan loads: the section's own
/// pieces (the stars, the Can-Do's line, the progress bar, the activity row)
/// drawn with nothing in them and shimmering, in the same column and with the
/// same gaps as the loaded section, so what lands replaces each piece where
/// it already stands. The Can-Do's name and the activity cards, whose content
/// is not known yet, are plain blocks at their loaded size.
class MissionCardSkeleton extends StatelessWidget {
  /// False for the collapsed course ([CourseItineraryPeek]), which stops at
  /// the progress bar.
  final bool activities;

  const MissionCardSkeleton({this.activities = true, super.key});

  /// The height the Can-Do's line keeps, loaded or loading, with or without
  /// More beside the name.
  static const double statementRowHeight = 40.0;

  // How many cards a Can-Do has is not known until it loads.
  static const int _cards = 2;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.surfaceContainerHigh;

    return Semantics(
      label: L10n.of(context).loadingPleaseWait,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: Shimmer.fromColors(
            baseColor: color,
            highlightColor: scheme.surfaceContainerHighest,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SkeletonStars(),
                const SizedBox(height: 8.0),
                // The Can-Do's name, starting at the section's edge like the
                // loaded line.
                SizedBox(
                  height: statementRowHeight,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: 0.55,
                      child: _SkeletonBlock(color: color, height: 18.0),
                    ),
                  ),
                ),
                // The progress bar, inside its tap padding.
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: MissionXpBar(
                    trackColor: color,
                    color: color,
                    fraction: 0.0,
                  ),
                ),
                if (activities) ...[
                  const SizedBox(height: 8.0),
                  // The activity row: cards inside the row's own padding.
                  SizedBox(
                    height: ActivityCarousel.defaultCardHeight(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: ActivityCarousel.defaultSpacing / 2.0,
                      ),
                      child: Row(
                        spacing: ActivityCarousel.defaultSpacing,
                        children: [
                          for (var i = 0; i < _cards; i++)
                            _SkeletonBlock(
                              color: color,
                              width: ActivityCarousel.defaultCardWidth(context),
                              radius: ActivityCarousel.cardRadius,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Unlit stars, as [ObjectiveStarRow] lays its stars out.
class _SkeletonStars extends StatelessWidget {
  const _SkeletonStars();

  // How many stars a course has is not known until it loads.
  static const int _stars = 6;

  @override
  Widget build(BuildContext context) {
    const inset = (ObjectiveStarRow.slotWidth - ObjectiveStar.size) / 2.0;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Transform.translate(
      offset: Offset(rtl ? inset : -inset, 0),
      child: Row(
        children: [
          for (var i = 0; i < _stars; i++)
            SizedBox(
              width: ObjectiveStarRow.slotWidth,
              height: ObjectiveStarRow.slotHeight,
              child: Center(
                child: RoundedMark.star(
                  context,
                  lit: false,
                  size: ObjectiveStar.size,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A plain rounded block standing in for content that is not known yet.
class _SkeletonBlock extends StatelessWidget {
  final Color color;
  final double? width;
  final double? height;
  final BorderRadius radius;

  const _SkeletonBlock({
    required this.color,
    this.width,
    this.height,
    this.radius = const BorderRadius.all(Radius.circular(8.0)),
  });

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: color, borderRadius: radius),
  );
}
