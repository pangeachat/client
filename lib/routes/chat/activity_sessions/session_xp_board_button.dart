import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/coursemate_avatar_stack_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_board.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_board_sheet.dart';

/// The session's XP at the goal band's end (#9559) and, once another player
/// holds a seat, their faces beside it, highest first, which open the session
/// board (#9930). The faces fit the band's XP slot, so the band keeps its
/// height and the media keeps its place. The whole slot opens the board, not
/// just the faces and total in it: they are about 20 px tall, and a thumb
/// that misses them would open the goal list instead.
class SessionXpBoardButton extends StatelessWidget {
  /// Faces before the +N badge: two fit the slot beside a total.
  static const int _maxFaces = 2;
  static const double _faceSize = 16.0;

  final Room room;

  /// Null outside a live session, where the total shows alone.
  final SessionXpBoard? board;

  /// The band's colour, which parts the faces.
  final Color ringColor;

  const SessionXpBoardButton({
    required this.room,
    required this.board,
    required this.ringColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final board = this.board;
    if (board == null) {
      return _XpSlotFit(child: GoalHeaderSessionXp(room: room));
    }
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final own = room.client.userID;
        final others = [
          for (final entry in board.entries)
            if (entry.userId != own)
              room.unsafeGetUserFromMemoryOrFallback(entry.userId),
        ];
        if (others.isEmpty) {
          return _XpSlotFit(child: GoalHeaderSessionXp(room: room));
        }
        return FocusRingTapTarget(
          shape: const StadiumBorder(),
          label: L10n.of(context).sessionXpBoardOpen,
          // The total inside is read after the label.
          excludeChildSemantics: false,
          onTap: () => SessionXpBoardSheet.show(context, board),
          child: _XpSlotFit(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 4.0,
                vertical: 2.0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4.0,
                children: [
                  CoursemateAvatarStack(
                    coursemates: others,
                    avatarSize: _faceSize,
                    ringColor: ringColor,
                    maxAvatars: _maxFaces,
                  ),
                  GoalHeaderSessionXp(room: room),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Fills the slot and sits its content at the end, scaled down rather than
/// cut when a large text size makes it wider than the slot.
class _XpSlotFit extends StatelessWidget {
  final Widget child;

  const _XpSlotFit({required this.child});

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: FittedBox(fit: BoxFit.scaleDown, child: child),
  );
}
