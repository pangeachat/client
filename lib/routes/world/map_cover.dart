import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// What the app draws over the map at one moment, in the map's own
/// coordinates, and so which part of the map a learner can see: the question
/// behind the "matches outside your view" notice and the course focus fit
/// (#10372). A pin inside the map's rectangle but under the rail, a panel or
/// the phone's sheet is not seen.
@immutable
class MapCover {
  /// The map inside the device's safe area and the open side panels.
  final Rect area;

  /// The controls drawn over [area]: the rail, the phone's sheet, the bars.
  final List<Rect> covered;

  const MapCover({required this.area, required this.covered});

  /// The room a camera fit leaves around what it fits, so a pin drawn around
  /// its point lands whole in the open map.
  static const double fitMargin = 64.0;

  /// The largest share of the open map's width or height [fitPadding] gives
  /// to its margin on one side. Half would leave nothing to fit into.
  static const double _maxMarginShare = 0.25;

  /// Whether a pin at [point] can be seen: inside [area], under no control.
  bool shows(Offset point) =>
      area.contains(point) && !covered.any((rect) => rect.contains(point));

  /// [shows] for a pin whose point projects to [point], on a map that
  /// repeats the world every [worldWidth] pixels: the map draws a pin on
  /// each copy of the world, so the copy to either side counts too. Zoomed
  /// out, or with the camera across the date line from the pin, that copy is
  /// the one in view.
  bool showsOnAnyCopy(Offset point, double worldWidth) =>
      shows(point) ||
      shows(point.translate(-worldWidth, 0)) ||
      shows(point.translate(worldWidth, 0));

  /// The largest rectangle of [area] that no control covers, or null when
  /// none is left.
  ///
  /// Its sides lie on the area's sides or a control's, so every pair of those
  /// is tried as the left and right side, and the tallest gap between the
  /// controls that reach into that column is taken. There are a dozen or so
  /// controls, so this is a few thousand comparisons.
  Rect? get largestOpenRect {
    final blocks = [
      for (final rect in covered)
        if (rect.overlaps(area)) rect.intersect(area),
    ];
    final xs = <double>{
      area.left,
      area.right,
      for (final block in blocks) ...[block.left, block.right],
    }.toList()..sort();

    Rect? best;
    var bestSize = 0.0;
    for (var i = 0; i < xs.length; i++) {
      for (var j = i + 1; j < xs.length; j++) {
        final left = xs[i], right = xs[j];
        final inColumn =
            blocks
                .where((block) => block.left < right && block.right > left)
                .toList()
              ..sort((a, b) => a.top.compareTo(b.top));
        var top = area.top;
        void take(double bottom) {
          final size = (right - left) * (bottom - top);
          if (bottom > top && size > bestSize) {
            bestSize = size;
            best = Rect.fromLTRB(left, top, right, bottom);
          }
        }

        for (final block in inColumn) {
          take(block.top);
          top = math.max(top, block.bottom);
        }
        take(area.bottom);
      }
    }
    return best;
  }

  /// Where a camera move should land what it brings into view:
  /// [largestOpenRect], [fitMargin] inside it. In a narrow opening the margin
  /// shrinks with it: a fixed one wider than the opening leaves no room, and
  /// a fit then lands anywhere (#10372, 1024x700 with the course card open).
  /// With no opening left it is [area], inset the same way.
  Rect get fitRect {
    final open = largestOpenRect ?? area;
    return Rect.fromLTRB(
      open.left + math.min(fitMargin, open.width * _maxMarginShare),
      open.top + math.min(fitMargin, open.height * _maxMarginShare),
      open.right - math.min(fitMargin, open.width * _maxMarginShare),
      open.bottom - math.min(fitMargin, open.height * _maxMarginShare),
    );
  }

  /// The padding that makes a camera fit over a map of [mapSize] land in
  /// [fitRect].
  EdgeInsets fitPadding(Size mapSize) {
    final rect = fitRect;
    return EdgeInsets.fromLTRB(
      rect.left,
      rect.top,
      mapSize.width - rect.right,
      mapSize.height - rect.bottom,
    );
  }
}
