import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:fluffychat/features/support/report/held_outline.dart';

/// A picture of the app as it is drawn now, with an outline around what the
/// user was holding on.
///
/// It holds what Flutter itself draws. A view the system or the browser draws
/// inside the app is blank in it: an embedded video, a web page, the camera.
abstract class ScreenPicture {
  /// Enough to read small text on a phone, and small enough to upload quickly.
  static const double _maxSide = 2000;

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
    HeldOutline.draw(
      canvas,
      screen.size,
      held: held,
      finger: finger,
      color: outline,
    );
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
}
