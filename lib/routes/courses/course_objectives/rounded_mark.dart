import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';

/// The Can-Do marks' two solid shapes, each with the same rounded corners: a
/// Can-Do's star, and the triangle that steps to the Can-Do beside it.
enum RoundedMarkShape {
  star(cornerWidth: 1.5),

  /// Points toward the end of the line: right, or left in a right-to-left
  /// language.
  forward(cornerWidth: 3.0),

  /// Points toward the start of the line.
  back(cornerWidth: 3.0);

  /// How thick a stroke, in a 24-unit box, rounds the shape's corners.
  final double cornerWidth;

  const RoundedMarkShape({required this.cornerWidth});

  /// The outline in a 24-unit box, read left to right.
  Path get _path {
    switch (this) {
      case RoundedMarkShape.star:
        const centre = Offset(12.0, 12.25);
        const outer = 9.6;
        const inner = 4.6;
        final path = Path();
        for (var i = 0; i < 10; i++) {
          final angle = -math.pi / 2 + i * math.pi / 5;
          final point =
              centre + Offset.fromDirection(angle, i.isEven ? outer : inner);
          i == 0
              ? path.moveTo(point.dx, point.dy)
              : path.lineTo(point.dx, point.dy);
        }
        return path..close();
      case RoundedMarkShape.forward:
        return Path()
          ..moveTo(8.5, 5.5)
          ..lineTo(16.0, 12.0)
          ..lineTo(8.5, 18.5)
          ..close();
      case RoundedMarkShape.back:
        return Path()
          ..moveTo(15.5, 5.5)
          ..lineTo(8.0, 12.0)
          ..lineTo(15.5, 18.5)
          ..close();
    }
  }
}

/// A [shape] filled with [fill] inside a thin [edge]. The fills are pale; the
/// edge is what clears the 3:1 floor for a mark on the page's surface.
class RoundedMark extends StatelessWidget {
  final RoundedMarkShape shape;
  final double size;
  final Color fill;
  final Color edge;

  const RoundedMark({
    required this.shape,
    required this.size,
    required this.fill,
    required this.edge,
    super.key,
  });

  /// A Can-Do's star wherever one is drawn: gold once [lit], light grey until
  /// then.
  factory RoundedMark.star(
    BuildContext context, {
    required bool lit,
    required double size,
  }) {
    final theme = Theme.of(context);
    return RoundedMark(
      shape: RoundedMarkShape.star,
      size: size,
      fill: lit ? theme.pangea.goldFixedDim : theme.colorScheme.outlineVariant,
      edge: lit ? theme.pangea.goldGraphic : theme.colorScheme.outline,
    );
  }

  /// The edge's width in logical pixels, the same at every [size].
  static const double edgeWidth = 1.0;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _RoundedMarkPainter(
      shape: shape,
      fill: fill,
      edge: edge,
      mirrored:
          shape != RoundedMarkShape.star &&
          Directionality.of(context) == TextDirection.rtl,
    ),
  );
}

class _RoundedMarkPainter extends CustomPainter {
  final RoundedMarkShape shape;
  final Color fill;
  final Color edge;
  final bool mirrored;

  const _RoundedMarkPainter({
    required this.shape,
    required this.fill,
    required this.edge,
    required this.mirrored,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    canvas.save();
    if (mirrored) {
      canvas.translate(size.width, 0.0);
      canvas.scale(-1.0, 1.0);
    }
    canvas.scale(scale);
    final path = shape._path;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      path,
      stroke
        ..color = edge
        ..strokeWidth = shape.cornerWidth + 2 * RoundedMark.edgeWidth / scale,
    );
    canvas.drawPath(
      path,
      stroke
        ..color = fill
        ..strokeWidth = shape.cornerWidth,
    );
    canvas.drawPath(path, Paint()..color = fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RoundedMarkPainter old) =>
      old.shape != shape ||
      old.fill != fill ||
      old.edge != edge ||
      old.mirrored != mirrored;
}
