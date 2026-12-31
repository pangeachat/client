import 'package:flutter/rendering.dart';

/// The line around what the user is holding on, the same while they hold and
/// in the report's picture.
class HeldOutline extends CustomPainter {
  final Rect held;
  final Color color;

  const HeldOutline({required this.held, required this.color});

  static const double _width = 4;
  static const double _gap = 4;
  static const Radius _corner = Radius.circular(8);

  /// How far outside [held] the line reaches.
  static const double reach = _gap + _width;

  /// The circle that stands for the finger where nothing under it has edges.
  static const double spotRadius = 32;

  @override
  void paint(Canvas canvas, Size size) =>
      draw(canvas, size, held: held, finger: held.center, color: color);

  /// Around [held], or around the [finger] when that is null.
  static void draw(
    Canvas canvas,
    Size size, {
    required Rect? held,
    required Offset finger,
    required Color color,
  }) {
    // Inside the screen even when the element touches its edge.
    final area = (Offset.zero & size).deflate(_width);
    final shape = held == null
        ? RRect.fromRectAndRadius(
            Rect.fromCircle(center: finger, radius: spotRadius),
            const Radius.circular(spotRadius),
          )
        : RRect.fromRectAndRadius(held.inflate(_gap).intersect(area), _corner);
    final line = Paint()..style = PaintingStyle.stroke;
    // The white edge keeps the line visible on any background.
    canvas.drawRRect(
      shape,
      line
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = _width * 2,
    );
    canvas.drawRRect(
      shape,
      line
        ..color = color
        ..strokeWidth = _width,
    );
  }

  @override
  bool shouldRepaint(HeldOutline old) => old.held != held || old.color != color;
}
