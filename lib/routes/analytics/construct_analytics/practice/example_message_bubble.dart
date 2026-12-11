import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A practice example drawn as the chat draws the message it came from, so
/// the learner recognises the sentence as one from their own conversations
/// (Will, 2026-12-11).
///
/// The learner's own message sits on the right in the primary bubble; anyone
/// else's sits on the left in the surface bubble, with the sender's avatar
/// beside it and their name above, as in a group chat. Under the bubble go
/// the chat's name, the message's date and time, and Open, which shows the
/// chat scrolled to the message. Chats open on the left and practice on the
/// right (routing.instructions.md, Panels are independent), so the session
/// stays open beside it.
///
/// [builder] draws the bubble's content in the text colour the bubble pairs
/// with. A session stored before the source was recorded has none: its
/// example is the primary bubble alone, as before. A chat the learner has
/// left is no longer on the device, so the sender falls back to their id,
/// and the chat name and Open are left out.
///
/// This may deserve a line in practice-exercises.instructions.md under "From
/// real messages", once that doc is trimmed to its word budget.
class ExampleMessageBubble extends StatelessWidget {
  final ExampleMessageSource? source;
  final Widget Function(BuildContext context, Color textColor) builder;

  const ExampleMessageBubble({
    required this.source,
    required this.builder,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = this.source;
    final client = source == null ? null : Matrix.of(context).client;
    final ownMessage = source == null || source.senderId == client?.userID;

    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ownMessage
            ? theme.colorScheme.primary
            : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppConfig.borderRadius),
      ),
      child: builder(
        context,
        ownMessage ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
      ),
    );
    if (source == null || client == null) return bubble;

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

    final footer = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0),
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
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
    );

    if (ownMessage) {
      return Align(
        alignment: Alignment.centerRight,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [bubble, footer],
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8.0,
        children: [
          Avatar(
            mxContent: sender?.avatarUrl,
            name: senderName,
            userId: source.senderId,
            client: client,
            size: 32.0,
            showPresence: false,
          ),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4.0, bottom: 4.0),
                  child: Text(
                    senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: senderName.timelineNameColor(theme.brightness),
                    ),
                  ),
                ),
                bubble,
                footer,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
