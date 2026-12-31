import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/support/support_event_extension.dart';

extension SupportQuietExtension on Timeline {
  /// The Synapse module's own time (`support_bot/quiet.py`).
  static const Duration _silence = Duration(hours: 24);

  /// Whether the support bot stays out of this chat, and so answers no request
  /// here: from a handover to the team, or a person's message, until 24 hours
  /// pass with no message from either side.
  bool get isSupportBotQuiet {
    var later = DateTime.now();
    for (final event in events) {
      if (event.type != EventTypes.Message) continue;
      if (later.difference(event.originServerTs) >= _silence) return false;
      if (event.originServerTs.isBefore(later)) later = event.originServerTs;
      // A removed message no longer says who wrote it.
      if (!event.isFromSupport || event.redacted) continue;
      if (event.isSupportHandover || !event.isBySupportBot) return true;
    }
    return false;
  }
}
