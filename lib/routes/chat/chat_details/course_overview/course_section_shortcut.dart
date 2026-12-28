import 'package:flutter/material.dart';

import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';

/// A course-page section's shortcut — the one-tap action a section offers
/// beside its "See all" (create a chat, invite a member), riding the header's
/// action row with it (#8744).
///
/// A plain icon, with its label beside it when [showLabel], and no pill
/// behind them: the header's actions read as one quiet set with the expand
/// button beside them.
class CourseSectionShortcut extends StatelessWidget {
  final IconData icon;

  /// The tooltip and accessible name, and the visible label when [showLabel].
  final String label;

  /// For a shortcut people miss as a bare icon (#9492).
  final bool showLabel;

  final VoidCallback onPressed;

  const CourseSectionShortcut({
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (!showLabel) {
      return IconButton(
        tooltip: label,
        visualDensity: VisualDensity.compact,
        color: Theme.of(context).colorScheme.onSurface,
        icon: Icon(icon, size: CourseSectionHeader.iconSize),
        onPressed: onPressed,
      );
    }
    return TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
      ),
      icon: Icon(icon, size: CourseSectionHeader.iconSize),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: onPressed,
    );
  }
}
