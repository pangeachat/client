import 'package:flutter/material.dart';

import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/overlay/message_card_clearance.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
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

/// Whether the screen is tall enough for an example in larger text, with the
/// choices under it still in view (Will, 2026-12-31). The height is counted in
/// lines of the reader's own text size, so large text does not grow twice.
bool practiceHasRoom(BuildContext context) =>
    MediaQuery.sizeOf(context).height /
        MediaQuery.textScalerOf(context).factorAt(AppConfig.messageFontSize) >=
    780.0;

/// The text of a practice example, larger where there is room for it.
TextStyle? practiceExampleStyle(BuildContext context) {
  final textTheme = Theme.of(context).textTheme;
  if (practiceHasRoom(context)) {
    return textTheme.titleMedium?.copyWith(fontSize: 20.0);
  }
  return FluffyThemes.isColumnMode(context)
      ? textTheme.titleMedium
      : textTheme.titleSmall;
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

/// A practice example drawn as the chat draws the message it came from, so
/// the learner recognises the sentence as one from their own conversations
/// (Will, 2026-12-11).
///
/// The learner's own message sits on the right in the primary bubble, with
/// their avatar beside it; anyone else's sits on the left in the surface
/// bubble, with the sender's avatar beside it and their name above, as in a
/// group chat. Under the bubble go the chat's name and the message's date and
/// time. There is no link to the message: the chat's toolbar would show the
/// meaning the item asks for (Will, 2026-12-13).
///
/// [builder] draws the bubble's content in the text colour the bubble pairs
/// with. A session stored before the source was recorded has none: its
/// example is the primary bubble alone, as before. A chat the learner has
/// left is no longer on the device, so the sender falls back to their id,
/// and the chat name is left out.
///
/// This may deserve a line in practice-exercises.instructions.md.
class ExampleMessageBubble extends StatelessWidget {
  final ExampleMessageSource? source;
  final Widget Function(BuildContext context, Color textColor) builder;

  const ExampleMessageBubble({
    required this.source,
    required this.builder,
    super.key,
  });

  /// The whole example, sender line and caption included, is the message a
  /// word card opened from one of its words keeps clear of.
  @override
  Widget build(BuildContext context) =>
      MessageCardClearance(child: _example(context));

  Widget _example(BuildContext context) {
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
      ],
    );

    final avatar = Avatar(
      mxContent: sender?.avatarUrl,
      name: senderName,
      userId: source.senderId,
      client: client,
      size: 32.0,
      showPresence: false,
    );

    if (ownMessage) {
      return Align(
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8.0,
          children: [
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [bubble, footer],
              ),
            ),
            avatar,
          ],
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
          avatar,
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
