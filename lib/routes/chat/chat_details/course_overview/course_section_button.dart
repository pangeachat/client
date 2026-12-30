import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';

/// A course-page section's expand button, opening the section's full subpage
/// within the card.
///
/// It rides its section header's action row (#8744), where it sits beside
/// the title and not below the section's content: a priority action, in
/// the same place for every section, reachable without scrolling the section
/// first. The header places it, so the button carries no padding or alignment
/// of its own.
///
/// A bare expand icon, with no label and no pill behind it: the section it
/// opens is already named by the header beside it. A screen reader gets no
/// such adjacency, which is why [section] names it in the tooltip and
/// accessible name: several buttons that all spoke "See all" would be
/// untellable apart.
class CourseSectionButton extends StatelessWidget {
  /// The section's display title, for the accessible name only.
  final String section;
  final VoidCallback onPressed;

  const CourseSectionButton({
    required this.section,
    required this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return IconButton(
      tooltip: l10n.seeAllSection(section),
      // The smallest size a finger can press: the compact button was 40.
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44.0, height: 44.0),
      icon: const Icon(
        Symbols.open_in_full,
        size: CourseSectionHeader.iconSize,
      ),
      onPressed: onPressed,
    );
  }
}
