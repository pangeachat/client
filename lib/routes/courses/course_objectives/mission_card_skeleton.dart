import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// REVIEW MOCK-UP. The course page's Can-Do section while its plan loads: the
/// section's own widgets (the stars, the progress bar, the two buttons) drawn
/// with nothing in them and shimmering, in the same column and with the same
/// gaps as the loaded section, so what lands replaces each piece where it
/// already stands. The Can-Do's name and the activity cards, whose content is
/// not known yet, are plain blocks at their loaded size.
class MissionCardSkeleton extends StatelessWidget {
  const MissionCardSkeleton({super.key});

  /// The height the Can-Do's name row keeps, loaded or loading, with or
  /// without a note icon beside the name.
  static const double statementRowHeight = 40.0;

  // How many stars and cards a course has is not known until it loads.
  static const int _stars = 6;
  static const int _cards = 2;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.surfaceContainerHigh;
    final wide = FluffyThemes.isColumnMode(context);
    // ActivityCarousel's own defaults.
    final rowHeight = wide ? 280.0 : 225.0;
    const rowSpacing = 16.0;
    final cardWidth = ActivityCarousel.defaultCardWidth(context);

    Widget block({double? width, double? height, double radius = 8.0}) =>
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.all(Radius.circular(radius)),
          ),
        );

    const starInset = (ObjectiveStarRow.slotWidth - ObjectiveStar.size) / 2.0;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    return Semantics(
      label: l10n.loadingPleaseWait,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: Shimmer.fromColors(
            baseColor: color,
            highlightColor: scheme.surfaceContainerHighest,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The stars, as ObjectiveStarRow lays them out.
                Transform.translate(
                  offset: Offset(rtl ? starInset : -starInset, 0),
                  child: Row(
                    spacing: 2.0,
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
                ),
                const SizedBox(height: 8.0),
                // The progress bar, inside its tap padding.
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: MissionXpBar(trackColor: color, segments: const []),
                ),
                const SizedBox(height: 4.0),
                // The Can-Do's name.
                SizedBox(
                  height: statementRowHeight,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: 0.55,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4.0),
                        child: block(height: 18.0),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8.0),
                // The activity row: cards inside the row's own padding.
                SizedBox(
                  height: rowHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: rowSpacing / 2.0,
                    ),
                    child: Row(
                      spacing: rowSpacing,
                      children: [
                        for (var i = 0; i < _cards; i++)
                          block(width: cardWidth, radius: 12.0),
                      ],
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
