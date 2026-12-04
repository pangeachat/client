import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/settings/protected_courses/managed_by_sheet.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// One settings line per Protected course managing the account, "Managed by
/// Spanish 2", for as long as it is managed (managed-accounts.instructions.md).
/// Tapping it shows who manages the account and what is on or off.
/// Nothing shows for an account no course manages, or while the read is out.
class ManagedByTiles extends StatefulWidget {
  const ManagedByTiles({super.key});

  @override
  State<ManagedByTiles> createState() => _ManagedByTilesState();
}

class _ManagedByTilesState extends State<ManagedByTiles> {
  final _store = ProtectedCourseStatusStore.instance;
  Map<String, String> _managedBy = const {};
  List<String> _shown = const [];

  @override
  void initState() {
    super.initState();
    // Live: the shell's prompt refreshes the store when a sync may have
    // changed it; opening settings reads it fresh too.
    _store.addListener(_show);
    // After the first frame: the names read inherited widgets, which
    // initState may not.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _show();
      _load();
    });
  }

  @override
  void dispose() {
    _store.removeListener(_show);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _store.refresh(Matrix.of(context).client);
    } catch (e, s) {
      // The line is informational: without the read it is left out, and the
      // failure is reported.
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> _show() async {
    if (!mounted) return;
    final managedBy =
        _store.statusOf(Matrix.of(context).client.userID)?.managedBy ??
        const <String>[];
    if (listEquals(managedBy, _shown)) return;
    _shown = managedBy;
    final names = managedBy.isEmpty
        ? const <String, String>{}
        : await protectedCourseNames(context, managedBy);
    if (mounted && identical(_shown, managedBy)) {
      setState(() => _managedBy = names);
    }
  }

  /// Who manages the account through [roomId] and what its controls allow,
  /// read-only.
  void _open(String roomId, String name) {
    final client = Matrix.of(context).client;
    ManagedBySheet.show(
      context,
      courseName: name,
      course: client.getRoomById(roomId),
      controls: _store
          .statusOf(client.userID)
          ?.courses
          .firstWhereOrNull((c) => c.roomId == roomId),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final MapEntry(key: roomId, value: name) in _managedBy.entries)
        ListTile(
          leading: const Icon(Icons.shield_outlined),
          title: Text(managedByLabel(L10n.of(context), name)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(roomId, name),
        ),
    ],
  );
}
