import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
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

  static const double height = 22.0;
  static const double _iconSize = 13.0;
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
            final full = constraints.maxWidth;
            final runs = <(MissionXpRingSegment, double, double)>[];
            var start = 0.0;
            for (final segment in segments) {
              final width = math.min(segment.fraction * full, full - start);
              if (width <= 0) continue;
              runs.add((segment, start, width));
              start += width;
            }
            return Stack(
              children: [
                // The last source first, so each earlier one lies over it.
                for (final (segment, start, width) in runs.reversed)
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: start + width,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: segment.color,
                        borderRadius: _radius,
                      ),
                    ),
                  ),
                for (final (segment, start, width) in runs)
                  if (segment.icon != null && width >= height)
                    PositionedDirectional(
                      start: start,
                      top: 0,
                      bottom: 0,
                      width: width,
                      child: Icon(
                        segment.icon,
                        size: _iconSize,
                        color: Theme.of(context).pangea.onGoldFixed,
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
