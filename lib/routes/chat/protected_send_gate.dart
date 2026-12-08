import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// The message box, or in its place the reason a Protected course's controls
/// refuse sending in [room] (managed-accounts.instructions.md), so a student
/// is not handed a box whose every message the server turns down. Follows
/// the account's controls as `/mine` is read again, and the course members
/// they turn on as those load.
class ProtectedSendGate extends StatelessWidget {
  final Room room;
  final double padding;
  final Widget child;

  const ProtectedSendGate({
    super.key,
    required this.room,
    required this.padding,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      ProtectedCourseStatusStore.instance,
      ProtectedRoomControls.membersLoaded,
    ]),
    builder: (context, _) {
      final refusal = room.sendRefusal;
      if (refusal == null) return child;
      final theme = Theme.of(context);
      return Container(
        margin: EdgeInsets.all(padding),
        constraints: const BoxConstraints(
          maxWidth: FluffyThemes.maxTimelineWidth,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: const BorderRadius.all(Radius.circular(24)),
        ),
        child: Row(
          spacing: 12,
          children: [
            Icon(
              Icons.shield_outlined,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            Expanded(
              child: Text(
                refusal.message(L10n.of(context), viewer: room.client.userID),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    },
  );
}
