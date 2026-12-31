import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/support/support_event_extension.dart';
import 'package:fluffychat/features/support/support_quiet_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';

extension RedoableAnswerExtension on Timeline {
  /// The one message the user can ask a bot to write again: the last from
  /// Pangea Bot or, in the support chat, from Support, unless it was written
  /// again already.
  String? get redoableAnswerId {
    final latest = events.firstWhereOrNull(
      (event) =>
          event.isVisibleInGui &&
          !event.isBotNotice &&
          event.senderId != room.client.userID &&
          (event.senderId == BotName.byEnvironment || event.isFromSupport),
    );
    if (latest == null ||
        latest.redacted ||
        latest.isFirstBotDMMessage ||
        latest.hasAggregatedEvents(this, RelationshipTypes.edit)) {
      return null;
    }
    // The server ignores a request in any of these cases, with no answer.
    if (latest.isFromSupport &&
        (!latest.isBySupportBot ||
            latest.isSupportHandover ||
            isSupportBotQuiet)) {
      return null;
    }
    return latest.eventId;
  }
}
