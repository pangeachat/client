import 'dart:ui';

/// A hold that is counting toward a report, in the coordinates of the app's
/// screen.
class CountedHold {
  final Offset finger;

  /// What the user is holding on, null when nothing under the finger has edges.
  final Rect? held;

  const CountedHold({required this.finger, required this.held});
}
