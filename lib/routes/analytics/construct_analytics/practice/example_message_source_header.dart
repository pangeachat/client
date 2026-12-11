import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Who sent a practice example, in which chat and when, shown above the
/// example so the learner can place the sentence in their own conversations.
///
/// A session stored before the source was recorded has none, and its
/// examples show no header. A chat the learner has left is no longer on the device, so the
/// header then falls back to the sender's id and leaves the chat name out,
/// and offers no Open.
///
/// Open shows the chat scrolled to the message. Chats open on the left and
/// practice on the right (routing.instructions.md, Panels are independent),
/// so the session stays open beside it and the learner returns to it.
///
/// Every standalone practice example shows this header (Will, 2026-12-11).
/// It may deserve a line in practice-exercises.instructions.md under "From
/// real messages", once that doc is trimmed to its word budget.
class ExampleMessageSourceHeader extends StatelessWidget {
  final ExampleMessageSource source;

  const ExampleMessageSourceHeader(this.source, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final client = Matrix.of(context).client;
    final room = client.getRoomById(source.roomId);
    final sender = room?.unsafeGetUserFromMemoryOrFallback(source.senderId);
    final senderName =
        sender?.calcDisplayname() ??
        source.senderId.localpart ??
        source.senderId;
    final roomName = room?.getLocalizedDisplayname(
      MatrixLocals(L10n.of(context)),
    );
    final time = source.timestamp.localizedTime(context);
    final caption = roomName == null || roomName == senderName
        ? time
        : '$roomName · $time';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8.0,
        children: [
          Avatar(
            mxContent: sender?.avatarUrl,
            name: senderName,
            userId: source.senderId,
            client: client,
            size: 28.0,
            showPresence: false,
          ),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  senderName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (room != null)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => NavigationUtil.goToSpaceRoute(
                source.roomId,
                [],
                context,
                event: source.eventId,
              ),
              child: Text(L10n.of(context).open),
            ),
        ],
      ),
    );
  }
}
