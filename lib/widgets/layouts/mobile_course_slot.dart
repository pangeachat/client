import 'package:flutter/widgets.dart';

/// A course drawn in its own slot of the phone bar, after the shortcut.
class MobileCourseSlot {
  final Widget icon;
  final String label;

  /// The course is the active workspace context.
  final bool selected;

  /// The cavity is showing this course's card, so a tap toggles it.
  final bool hostsCavity;
  final VoidCallback onTap;

  const MobileCourseSlot({
    required this.icon,
    required this.label,
    required this.selected,
    required this.hostsCavity,
    required this.onTap,
  });
}
