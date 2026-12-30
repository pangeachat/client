import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// A picture of the app as it is drawn now, with an outline around what the
/// user was holding on.
///
/// It holds what Flutter itself draws. A view the system or the browser draws
/// inside the app is blank in it: an embedded video, a web page, the camera.
abstract class ScreenPicture {
  /// Enough to read small text on a phone, and small enough to upload quickly.
  static const double _maxSide = 2000;

  static const double _outlineWidth = 4;
  static const double _outlineGap = 4;
  static const Radius _outlineCorner = Radius.circular(8);

  /// The circle drawn where the finger was when nothing under it has edges.
  static const double _spotRadius = 32;

  /// [held] is what to outline and [finger] where the hold was, both in the
  /// coordinates of [screen]. Returns the picture as a PNG.
  static Future<Uint8List> take({
    required RenderRepaintBoundary screen,
    required double devicePixelRatio,
    required Rect? held,
    required Offset finger,
    required Color outline,
  }) async {
    final scale = min(devicePixelRatio, _maxSide / screen.size.longestSide);
    final plain = await screen.toImage(pixelRatio: scale);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawImage(plain, Offset.zero, Paint());
    canvas.scale(scale);
    _drawOutline(canvas, screen.size, held, finger, outline);
    final drawing = recorder.endRecording();
    final outlined = await drawing.toImage(plain.width, plain.height);
    try {
      final data = await outlined.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('The picture could not be encoded');
      return data.buffer.asUint8List();
    } finally {
      plain.dispose();
      drawing.dispose();
      outlined.dispose();
    }
  }

  static void _drawOutline(
    Canvas canvas,
    Size size,
    Rect? held,
    Offset finger,
    Color color,
  ) {
    // Inside the picture even when the element touches the screen's edge.
    final area = (Offset.zero & size).deflate(_outlineWidth);
    final shape = held == null
        ? RRect.fromRectAndRadius(
            Rect.fromCircle(center: finger, radius: _spotRadius),
            const Radius.circular(_spotRadius),
          )
        : RRect.fromRectAndRadius(
            held.inflate(_outlineGap).intersect(area),
            _outlineCorner,
          );
    final line = Paint()..style = PaintingStyle.stroke;
    // The white edge keeps the line visible on any background.
    canvas.drawRRect(
      shape,
      line
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = _outlineWidth * 2,
    );
    canvas.drawRRect(
      shape,
      line
        ..color = color
        ..strokeWidth = _outlineWidth,
    );
  }
}
