import 'package:flutter/material.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Asks for a photo and a bio while either is missing, and opens whichever is
/// missing first. Not shown to a managed student, whose profile the app keeps
/// out of view (managed-accounts.instructions.md).
class CompleteProfileTile extends StatelessWidget {
  final String? userId;
  final bool needsPhoto;
  final bool needsBio;
  final VoidCallback onAddPhoto;
  final VoidCallback onAddBio;

  const CompleteProfileTile({
    required this.userId,
    required this.needsPhoto,
    required this.needsBio,
    required this.onAddPhoto,
    required this.onAddBio,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (!needsPhoto && !needsBio) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: ProtectedCourseStatusStore.instance,
      builder: (context, _) =>
          ProtectedCourseStatusStore.instance.isManaged(userId) == true
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: ListTile(
                leading: const Icon(Icons.waving_hand_outlined),
                title: Text(L10n.of(context).completeProfileNudge),
                trailing: const Icon(Icons.chevron_right),
                tileColor: theme.colorScheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.0),
                ),
                onTap: needsPhoto ? onAddPhoto : onAddBio,
              ),
            ),
    );
  }
}
