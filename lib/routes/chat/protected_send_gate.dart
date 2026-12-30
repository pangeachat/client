import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/suspended_message_composer.dart';

/// The message box, or in its place the reason a Protected course's controls
/// refuse sending in [room] (managed-accounts.instructions.md), so a student
/// is not handed a box whose every message the server turns down. A
/// suspended account sees the one paused line, and in a chat it may still
/// write in, a plain-text box under it ([SuspendedMessageComposer]). Follows
/// the account's controls as `/mine` is read again, and the course members
/// they turn on as those load.
class ProtectedSendGate extends StatefulWidget {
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
  State<ProtectedSendGate> createState() => _ProtectedSendGateState();
}

class _ProtectedSendGateState extends State<ProtectedSendGate> {
  Room get room => widget.room;

  @override
  void initState() {
    super.initState();
    // A suspension ends without a sync the app hears: opening a chat reads
    // `/mine` again, so a reinstated student gets the box back.
    final userId = room.client.userID;
    if (ProtectedCourseStatusStore.instance.isSuspended(userId)) {
      ProtectedCourseStatusStore.instance.refreshFor(userId);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      ProtectedCourseStatusStore.instance,
      ProtectedRoomControls.membersLoaded,
    ]),
    builder: (context, _) {
      if (ProtectedCourseStatusStore.instance.isSuspended(room.client.userID) &&
          room.suspendedMessageAllowed) {
        return SuspendedMessageComposer(
          key: ValueKey(room.id),
          room: room,
          padding: widget.padding,
        );
      }
      final refusal = room.sendRefusal;
      if (refusal == null) return widget.child;
      final theme = Theme.of(context);
      return Container(
        margin: EdgeInsets.all(widget.padding),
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
