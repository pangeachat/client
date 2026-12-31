import 'dart:ui';

import 'package:flutter/gestures.dart';

/// Watches one press in what the device reports, for when the app itself has
/// cancelled it: opening a menu on a long press makes Flutter tell every
/// widget the press is over, and nothing more about it, while the finger is
/// still down.
class RawPressWatch {
  final PointerDownEvent _press;
  final double _devicePixelRatio;

  /// The finger lifted or moved, or another one joined it.
  final VoidCallback _onEnded;

  final PlatformDispatcher _platform =
      GestureBinding.instance.platformDispatcher;
  late final PointerDataPacketCallback? _next;

  RawPressWatch(this._press, this._devicePixelRatio, this._onEnded) {
    _next = _platform.onPointerDataPacket;
    _platform.onPointerDataPacket = _onPacket;
  }

  void _onPacket(PointerDataPacket packet) {
    if (packet.data.any(_ends)) _onEnded();
    _next?.call(packet);
  }

  bool _ends(PointerData data) {
    if (data.device != _press.device) return data.change == PointerChange.down;
    final position = Offset(data.physicalX, data.physicalY) / _devicePixelRatio;
    return switch (data.change) {
      PointerChange.up || PointerChange.cancel || PointerChange.remove => true,
      PointerChange.move => (position - _press.position).distance > kTouchSlop,
      _ => false,
    };
  }

  void stop() => _platform.onPointerDataPacket = _next;
}
