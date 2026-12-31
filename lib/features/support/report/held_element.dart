import 'package:flutter/rendering.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// What the user is holding on: the nearest button, field or labeled element
/// under the finger.
class HeldElement {
  final RenderBox _box;
  final RenderBox _screen;

  /// Where it was when the finger went down.
  final Rect _initialBounds;

  HeldElement._(this._box, this._screen)
    : _initialBounds = _boundsOf(_box, _screen);

  /// A larger element is a page or a panel, whose outline would say nothing.
  static const double _maxShareOfScreen = 0.5;

  /// The element at [position] on [screen], or null when there is only
  /// background there, or a drawing with no elements of its own such as the
  /// map. Reads the drawn tree, not the semantics tree, which on web exists
  /// only while a screen reader is on.
  static HeldElement? find(RenderBox screen, Offset position) {
    final hits = BoxHitTestResult();
    screen.hitTest(hits, position: position);
    RenderBox? text;
    // Innermost first.
    for (final hit in hits.path) {
      final target = hit.target;
      if (target is! RenderBox || !target.hasSize || target == screen) continue;
      final bounds = _boundsOf(target, screen);
      if (bounds.isEmpty ||
          bounds.width * bounds.height >
              screen.size.width * screen.size.height * _maxShareOfScreen) {
        continue;
      }
      if (_isElement(target)) return HeldElement._(target, screen);
      // Not a picture: one that says something has a label, and the map is
      // drawn as a grid of them.
      if (target is RenderParagraph) text ??= target;
    }
    return text == null ? null : HeldElement._(text, screen);
  }

  static bool _isElement(RenderBox box) => switch (box) {
    RenderEditable() => true,
    RenderSemanticsGestureHandler(:final onTap, :final onLongPress) =>
      onTap != null || onLongPress != null,
    RenderSemanticsAnnotations(:final properties) =>
      properties.button == true ||
          properties.link == true ||
          properties.textField == true ||
          properties.slider == true ||
          properties.onTap != null ||
          properties.onLongPress != null ||
          (properties.label?.isNotEmpty ?? false),
    _ => false,
  };

  static Rect _boundsOf(RenderBox box, RenderBox screen) =>
      MatrixUtils.transformRect(
        box.getTransformTo(screen),
        Offset.zero & box.size,
      ).intersect(Offset.zero & screen.size);

  /// Where it is now, or where it was if it has left the screen since.
  Rect get bounds {
    if (!_box.attached || !_screen.attached || !_box.hasSize) {
      return _initialBounds;
    }
    try {
      final now = _boundsOf(_box, _screen);
      return now.isEmpty ? _initialBounds : now;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'reason': 'held element'});
      return _initialBounds;
    }
  }
}
