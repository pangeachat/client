import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// A Mission's star: a dark outline until it is lit, then bright gold inside
/// that outline — the outline carries the contrast on a light surface.
class MissionStar extends StatelessWidget {
  /// How many stars it stands for: lit from the first, with their number in a
  /// badge from the second.
  final int stars;
  final double size;
  final bool _inCourse;

  /// The learner's own stars for a Mission, whatever a course asks for
  /// (#10087).
  const MissionStar({required this.stars, required this.size, super.key})
    : _inCourse = false;

  /// A Mission in a course, lit once it is [complete] there.
  const MissionStar.inCourse({
    required bool complete,
    required this.size,
    super.key,
  }) : stars = complete ? 1 : 0,
       _inCourse = true;

  /// What the learner's [stars] for a Mission read as, or null for none.
  static String? labelFor(int stars, L10n l10n) => switch (stars) {
    <= 0 => null,
    1 => l10n.missionStarEarned,
    _ => '${l10n.missionStarEarned} $stars',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final lit = stars > 0;
    return Semantics(
      label: _inCourse
          ? (lit ? l10n.activityCompleted : null)
          : labelFor(stars, l10n),
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: Badge(
            isLabelVisible: stars > 1,
            label: Text('$stars'),
            backgroundColor: theme.colorScheme.primary,
            textColor: theme.colorScheme.onPrimary,
            largeSize: MediaQuery.textScalerOf(context).scale(16.0),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (lit)
                  Icon(
                    Icons.star_rounded,
                    size: size * 0.9,
                    color: theme.pangea.goldFixedDim,
                  ),
                Icon(
                  Icons.star_outline_rounded,
                  size: size,
                  color: theme.colorScheme.onSurface,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
