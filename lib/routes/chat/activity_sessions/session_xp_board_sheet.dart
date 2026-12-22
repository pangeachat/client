import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_board.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_entry.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/widgets/avatar.dart';

/// The session board: each learner's XP this session, highest first, kept
/// current while it is open. A learner whose app sends none shows a dash.
class SessionXpBoardSheet extends StatelessWidget {
  static const double _avatarSize = 32.0;

  final SessionXpBoard board;

  const SessionXpBoardSheet({required this.board, super.key});

  static Future<void> show(BuildContext context, SessionXpBoard board) =>
      showAdaptiveBottomSheet(
        context: context,
        builder: (context) => SessionXpBoardSheet(board: board),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final room = board.room;
    return SafeArea(
      child: ListenableBuilder(
        listenable: board,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        l10n.sessionXpBoardTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  CloseButton(onPressed: Navigator.of(context).pop),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final entry in board.entries)
                    _SessionXpBoardRow(
                      room: room,
                      entry: entry,
                      avatarSize: _avatarSize,
                    ),
                ],
              ),
            ),
            if (board.loadFailed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  l10n.sessionXpBoardLoadFailed,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 8.0),
          ],
        ),
      ),
    );
  }
}

class _SessionXpBoardRow extends StatelessWidget {
  final Room room;
  final SessionXpEntry entry;
  final double avatarSize;

  const _SessionXpBoardRow({
    required this.room,
    required this.entry,
    required this.avatarSize,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final user = room.unsafeGetUserFromMemoryOrFallback(entry.userId);
    final isOwn = entry.userId == room.client.userID;
    final name = user.localizedDisplayname(l10n);
    final xp = entry.xp;
    return ListTile(
      leading: Avatar(
        mxContent: user.avatarUrl,
        name: name,
        userId: user.id,
        size: avatarSize,
        showPresence: false,
      ),
      title: Text(
        isOwn ? l10n.you : name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isOwn ? const TextStyle(fontWeight: FontWeight.bold) : null,
      ),
      trailing: xp == null
          ? Text(
              '–',
              semanticsLabel: l10n.sessionXpNotShown,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : GoalXpText(l10n.xpAmount(xp)),
    );
  }
}
