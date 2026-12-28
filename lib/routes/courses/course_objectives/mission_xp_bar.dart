import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';

/// A Mission's XP as a thick horizontal bar on the course page's Mission card
/// (#9559): [segments] laid end to end from the start edge over a [trackColor]
/// track, clamped so together they never pass the end. Each segment runs back
/// under the one before it, so each ends in the bar's own rounded end, and
/// carries its source's icon where it has room.
class MissionXpBar extends StatelessWidget {
  final List<MissionXpRingSegment> segments;
  final Color trackColor;

  const MissionXpBar({
    required this.segments,
    required this.trackColor,
    super.key,
  });

  static const double height = 10.0;

  /// REVIEW MOCK-UP: the fill sits this far inside the track on every side,
  /// so a hairline of the track rims it, as on the level bar.
  static const double _rim = 1.5;
  static const BorderRadius _radius = BorderRadius.all(
    Radius.circular(height / 2),
  );

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: _radius,
    child: ColoredBox(
      color: trackColor,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // REVIEW MOCK-UP: one fill for the whole total. Which kind of
            // XP it came from is in the tooltip, not the bar.
            if (segments.isEmpty) return const SizedBox.shrink();
            final full = constraints.maxWidth;
            final fraction = segments
                .fold<double>(0.0, (sum, segment) => sum + segment.fraction)
                .clamp(0.0, 1.0);
            final width = fraction * full - 2 * _rim;
            if (width <= 0) return const SizedBox.shrink();
            return Stack(
              children: [
                PositionedDirectional(
                  start: _rim,
                  top: _rim,
                  bottom: _rim,
                  width: math.max(width, height - 2 * _rim),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: segments.first.color,
                      borderRadius: _radius,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
