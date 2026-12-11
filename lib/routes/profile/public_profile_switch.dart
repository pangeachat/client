import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// The "found in search" switch. Not offered to a managed student: the app
/// hides what a student may not use (managed-accounts.instructions.md), and
/// the homeserver's search treats a managed student as not public whatever
/// the setting, so hiding it leaves nothing on.
class PublicProfileSwitch extends StatelessWidget {
  final String? userId;
  final bool value;
  final ValueChanged<bool> onChanged;

  const PublicProfileSwitch({
    required this.userId,
    required this.value,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ProtectedCourseStatusStore.instance,
    builder: (context, _) =>
        ProtectedCourseStatusStore.instance.isManaged(userId) == true
        ? const SizedBox.shrink()
        : SwitchListTile.adaptive(
            value: value,
            onChanged: onChanged,
            title: Text(L10n.of(context).publicProfileTitle),
            subtitle: Text(L10n.of(context).publicProfileDesc),
            activeThumbColor: Theme.of(context).pangea.successFixedDim,
          ),
  );
}
