import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// An outline of straight lines and quarter circles that can draw any stretch
/// of itself: a dash, or the filled part of a progress ring.
///
/// It stands in for `PathMetric.extractPath`, which on web leaks native memory
/// on every call until drawing stops for good (flutter/flutter#195093, fixed
/// after Flutter 3.50). A painter calls it on every repaint, so a tab left
/// open runs out. `outline_path_test` keeps `extractPath` out of `lib/`.
class OutlinePath {
  OutlinePath(this._position);

  /// [rrect]'s outline, clockwise from the bottom of its left edge. Corners
  /// are drawn as circles of their horizontal radius.
  factory OutlinePath.rrect(RRect rrect) {
    // Shrinks radii that do not fit the box, as drawing the RRect would.
    final r = rrect.scaleRadii();
    return OutlinePath(Offset(r.left, r.bottom - r.blRadiusX))
      ..lineTo(Offset(r.left, r.top + r.tlRadiusX))
      ..corner(OutlineCorner.topLeft, r.tlRadiusX)
      ..lineTo(Offset(r.right - r.trRadiusX, r.top))
      ..corner(OutlineCorner.topRight, r.trRadiusX)
      ..lineTo(Offset(r.right, r.bottom - r.brRadiusX))
      ..corner(OutlineCorner.bottomRight, r.brRadiusX)
      ..lineTo(Offset(r.left + r.blRadiusX, r.bottom))
      ..corner(OutlineCorner.bottomLeft, r.blRadiusX);
  }

  Offset _position;
  final List<_Piece> _pieces = [];

  double get length => _pieces.fold(0, (sum, piece) => sum + piece.length);

  void lineTo(Offset end) => _add(_Line(_position, end));

  /// Turns clockwise through [corner] on a circle of [radius].
  void corner(OutlineCorner corner, double radius) {
    final start = corner.startAngle;
    final center = _position - Offset.fromDirection(start, radius);
    _add(_Arc(center, radius, start));
  }

  void _add(_Piece piece) {
    _position = piece.at(piece.length);
    if (piece.length > 0) _pieces.add(piece);
  }

  /// Adds the stretch from [start] to [end], measured along the outline, to
  /// [path] as a line of its own.
  void addStretch(Path path, double start, double end) {
    var pieceStart = 0.0;
    var drawing = false;
    for (final piece in _pieces) {
      final from = math.max(start - pieceStart, 0.0);
      final to = math.min(end - pieceStart, piece.length);
      if (from < to) {
        if (!drawing) {
          final first = piece.at(from);
          path.moveTo(first.dx, first.dy);
          drawing = true;
        }
        piece.addTo(path, from, to);
      }
      pieceStart += piece.length;
    }
  }
}

/// The corners of a box, each with the angle at which a clockwise outline
/// enters it.
enum OutlineCorner {
  topLeft(math.pi),
  topRight(-math.pi / 2),
  bottomRight(0),
  bottomLeft(math.pi / 2);

  const OutlineCorner(this.startAngle);

  final double startAngle;
}

sealed class _Piece {
  double get length;

  Offset at(double distance);

  /// Continues [path], which already stands at [from], to [to].
  void addTo(Path path, double from, double to);
}

class _Line extends _Piece {
  _Line(this.start, this.end);

  final Offset start;
  final Offset end;

  @override
  late final double length = (end - start).distance;

  @override
  Offset at(double distance) =>
      length == 0 ? end : Offset.lerp(start, end, distance / length)!;

  @override
  void addTo(Path path, double from, double to) {
    final end = at(to);
    path.lineTo(end.dx, end.dy);
  }
}

class _Arc extends _Piece {
  _Arc(this.center, this.radius, this.startAngle);

  final Offset center;
  final double radius;
  final double startAngle;

  @override
  late final double length = radius * math.pi / 2;

  double _angle(double distance) =>
      radius == 0 ? startAngle : startAngle + distance / radius;

  @override
  Offset at(double distance) =>
      center + Offset.fromDirection(_angle(distance), radius);

  @override
  void addTo(Path path, double from, double to) => path.arcTo(
    Rect.fromCircle(center: center, radius: radius),
    _angle(from),
    (to - from) / radius,
    false,
  );
}
