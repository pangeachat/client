import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'package:fluffychat/features/quests/models/quest_activity_card.dart';

/// Geometry for a view that may cross the date line (#10374).
///
/// The map wraps east to west, so a view centred on the Pacific shows both
/// sides of the 180° meridian at once. flutter_map's own answers assume one
/// copy of the world: `LatLngBounds.west`/`east` clamp at ±180 and
/// `LatLngBounds.contains` compares against them, and
/// `MapCamera.latLngToScreenOffset` places a point on the copy the camera's
/// centre sits in, a whole world away from where the marker layer draws it.
/// These go through `longitudeCenter`/`longitudeWidth` instead, which
/// flutter_map does not clamp.
extension WrappedLatLngBounds on LatLngBounds {
  /// Whether the view shows every longitude at least once.
  bool get _showsEveryLongitude => longitudeWidth >= 360;

  /// Whether [point] is in the view, on either side of the date line.
  bool containsWrapped(LatLng point) {
    if (point.latitude < south || point.latitude > north) return false;
    if (_showsEveryLongitude) return true;
    return wrapLongitudeDelta(point.longitude - longitudeCenter).abs() <=
        longitudeWidth / 2;
  }

  /// The view's west edge, in [-180, 180]. Greater than [wrappedEast] when
  /// the view crosses the date line, which is how the map read's `min_lng` and
  /// `max_lng` say so.
  double get wrappedWest => _showsEveryLongitude
      ? LatLngBounds.minLongitude
      : wrapLongitudeDelta(longitudeCenter - longitudeWidth / 2);

  /// The view's east edge, in [-180, 180].
  double get wrappedEast => _showsEveryLongitude
      ? LatLngBounds.maxLongitude
      : wrapLongitudeDelta(longitudeCenter + longitudeWidth / 2);
}

extension WrappedMapCamera on MapCamera {
  /// Where [point] draws on screen, on the copy of the world nearest the
  /// view's centre: the copy the marker layer shows when the point is in view.
  Offset wrappedScreenOffset(LatLng point) {
    final centre = projectAtZoom(center);
    var projected = projectAtZoom(point);
    final worldWidth = getWorldWidthAtZoom();
    if (worldWidth > 0) {
      final dx = projected.dx - centre.dx;
      final nearest = dx - worldWidth * (dx / worldWidth).round();
      projected = Offset(centre.dx + nearest, projected.dy);
    }
    if (rotation != 0.0) {
      projected = rotatePoint(centre, projected, counterRotation: false);
    }
    return projected - (centre - nonRotatedSize.center(Offset.zero));
  }
}

/// The cards whose place [view] shows: what the map ranks into pins, and what
/// the empty-map card counts as a match in view.
List<QuestActivityCard> cardsInView(
  Iterable<QuestActivityCard> cards,
  LatLngBounds view,
) => [
  for (final card in cards)
    if (card.point case final point? when view.containsWrapped(point)) card,
];

/// [degrees] wrapped into (-180, 180].
double wrapLongitudeDelta(double degrees) {
  final wrapped = degrees % 360; // Dart's % is non-negative here.
  return wrapped > 180 ? wrapped - 360 : wrapped;
}
