import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';

/// Tells a student they graduated from a Protected course
/// (managed-accounts.instructions.md, Graduation): what they keep, what they
/// can now do, and their next Can-Do, one tap away. It returns true when that
/// is tapped; closed without it, it is shown again the next time the app
/// opens.
class GraduationSheet extends StatelessWidget {
  final String courseName;

  const GraduationSheet({super.key, required this.courseName});

  static Future<bool?> show(
    BuildContext context, {
    required String courseName,
  }) => showAdaptiveBottomSheet<bool>(
    context: context,
    builder: (context) => GraduationSheet(courseName: courseName),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Icon(Icons.school_outlined, size: 48, color: theme.primaryColor),
            Text(
              l10n.graduatedFromCourse(courseName),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(l10n.graduatedYouKeep),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_open_outlined),
              title: Text(l10n.graduatedYouCanNow),
            ),
            // Opens the course they graduated from, whose Can-Do card is
            // their next Can-Do.
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.graduatedNextCanDo(CanDoTerm.singular)),
            ),
          ],
        ),
      ),
    );
  }
}
