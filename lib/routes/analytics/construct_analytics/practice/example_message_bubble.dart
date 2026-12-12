import 'package:flutter/material.dart';

import 'package:intl/intl.dart';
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

/// When the example's message was sent: the time today, the weekday and time
/// within the last week, and before that the date in numbers, in the
/// reader's order with a two-digit year, such as 12/3/26 (Will, 2026-12-12).
String _sentAt(BuildContext context, DateTime sent) {
  final age = DateTime.now().difference(sent);
  if (age < const Duration(days: 7)) return sent.localizedTime(context);
  final locale = Localizations.localeOf(context).languageCode;
  final pattern = (DateFormat.yMd(locale).pattern ?? 'M/d/y').replaceAll(
    RegExp('y+'),
    'yy',
  );
  return DateFormat(pattern, locale).format(sent);
}

/// The bubble itself, in the chat's colours for the learner's own message or
/// someone else's (message.dart).
Widget _bubble(
  BuildContext context,
  bool ownMessage,
  Widget Function(BuildContext context, Color textColor) builder,
) {
  final theme = Theme.of(context);
  return Container(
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
}

/// The colour the chat gives a player's controls and links inside a bubble
/// whose text is [textColor] (message.dart): the text colour on the learner's
/// own primary bubble, otherwise the primary colour in light mode.
Color practiceBubbleLinkColor(BuildContext context, Color textColor) {
  final theme = Theme.of(context);
  if (textColor == theme.colorScheme.onPrimary) return textColor;
  return theme.brightness == Brightness.light
      ? theme.colorScheme.primary
      : theme.colorScheme.onSurface;
}

/// Something the learner made in practice, such as a read-aloud take, drawn
/// as their own message: the primary bubble on the right, with [caption]
/// under it where a sent message shows its time.
class LearnerMessageBubble extends StatelessWidget {
  final String caption;
  final Widget Function(BuildContext context, Color textColor) builder;

  const LearnerMessageBubble({
    required this.caption,
    required this.builder,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerRight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _bubble(context, true, builder),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 2.0),
            child: Text(
              caption,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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

    final bubble = _bubble(context, ownMessage, builder);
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
    final time = _sentAt(context, source.timestamp);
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
          // An icon the size of the caption's text, named Open for a screen
          // reader and on hover (Will, 2026-12-12).
          IconButton(
            tooltip: L10n.of(context).open,
            visualDensity: VisualDensity.compact,
            iconSize: MediaQuery.textScalerOf(
              context,
            ).scale(theme.textTheme.bodySmall?.fontSize ?? 12.0),
            color: theme.colorScheme.primary,
            icon: const Icon(Icons.open_in_new),
            onPressed: () => NavigationUtil.goToSpaceRoute(
              source.roomId,
              [],
              context,
              event: source.eventId,
            ),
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
