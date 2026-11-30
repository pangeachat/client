import 'package:flutter/material.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// One settings line per Protected course managing the account, "Managed by
/// Spanish 2", for as long as it is managed (managed-accounts.instructions.md).
/// Nothing shows for an account no course manages, or while the read is out.
class ManagedByTiles extends StatefulWidget {
  const ManagedByTiles({super.key});

  @override
  State<ManagedByTiles> createState() => _ManagedByTilesState();
}

class _ManagedByTilesState extends State<ManagedByTiles> {
  Map<String, String> _managedBy = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await Matrix.of(context).client.protectedCourseStatus();
      if (!mounted || status.managedBy.isEmpty) return;
      final names = await protectedCourseNames(context, status.managedBy);
      if (mounted) setState(() => _managedBy = names);
    } catch (e, s) {
      // The line is informational: without the read it is left out, and the
      // failure is reported.
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final name in _managedBy.values)
        ListTile(
          leading: const Icon(Icons.shield_outlined),
          title: Text(managedByLabel(L10n.of(context), name)),
        ),
    ],
  );
}
