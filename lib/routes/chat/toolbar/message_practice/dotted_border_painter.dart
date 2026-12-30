import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/utils/outline_path.dart';

class DottedBorderPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  final double dashWidth;
  final double dashSpace;
  final BorderRadius borderRadius;

  DottedBorderPainter({
    required this.color,
    this.strokeWidth = 2.0,
    this.dashWidth = 4.0,
    this.dashSpace = 4.0,
    required this.borderRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    // A stroke is centred on its path, so drawing on the full rect puts half
    // the dash outside the blank and leaves it sitting proud of the fill it
    // is meant to outline. Inset by half the stroke, and tighten the radius
    // by the same amount so the corners still follow the fill.
    final inset = strokeWidth / 2;
    final box = (Offset.zero & size).deflate(inset);
    // Smaller than the stroke: there is no outline to follow.
    if (box.isEmpty) return;
    final outline = OutlinePath.rrect(
      (borderRadius - BorderRadius.circular(inset)).toRRect(box),
    );

    final dashPath = Path();
    final length = outline.length;
    for (
      var distance = 0.0;
      distance < length;
      distance += dashWidth + dashSpace
    ) {
      outline.addStretch(dashPath, distance, distance + dashWidth);
    }

    canvas.drawPath(dashPath, paint);
  }

  @override
  bool shouldRepaint(covariant DottedBorderPainter oldDelegate) {
    // A theme switch hands the paint a new color; painting from the old
    // delegate would keep the previous theme's border on screen.
    return oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.dashWidth != dashWidth ||
        oldDelegate.dashSpace != dashSpace ||
        oldDelegate.borderRadius != borderRadius;
  }
}
