import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A Can-Do's XP as a thin horizontal bar on the course page's Can-Do card
/// (#9559): one fill for the whole total, from the start edge over a
/// [trackColor] track. Which kind of XP it came from is in the bar's tooltip,
/// not the bar.
class MissionXpBar extends StatelessWidget {
  /// The share of the track that is filled, clamped to the whole of it.
  final double fraction;
  final Color color;
  final Color trackColor;

  const MissionXpBar({
    required this.fraction,
    required this.color,
    required this.trackColor,
    super.key,
  });

  static const double height = 10.0;

  /// The fill sits this far inside the track on every side, so a hairline of
  /// the track rims it, as on the level bar.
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
            final width =
                fraction.clamp(0.0, 1.0) * constraints.maxWidth - 2 * _rim;
            return Stack(
              children: [
                PositionedDirectional(
                  start: _rim,
                  top: _rim,
                  bottom: _rim,
                  // Never narrower than its own rounded ends: an empty bar
                  // still shows a dot of the fill at its start, which says
                  // what the bar is and that the rest of it is unfilled.
                  width: math.max(width, height - 2 * _rim),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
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
