import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/features/support/support_event_keys.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';

extension SupportEventExtension on Event {
  /// Sent by the Support account in the user's own chat with it.
  bool get isFromSupport =>
      room.isSupportDM && senderId == Environment.supportUserId;

  /// Of a message [isFromSupport]: the bot wrote it, not a person on the team.
  bool get isBySupportBot => content[SupportEventKeys.supportBot] == true;

  /// Of a message [isFromSupport]: it handed the chat to the team.
  bool get isSupportHandover => content[SupportEventKeys.escalated] == true;

  /// The app path of the screen this answer offers, or null. Followed only on
  /// a message [isFromSupport]: some paths do more than open a page (a
  /// join-code link submits the join), and any Matrix user can put the key in
  /// an event they send (deep-linking.instructions.md).
  String? get supportDestinationPath {
    if (!isFromSupport || redacted) return null;
    final path = content.tryGet<String>(
      BotEventExtension.noticeDestinationPathKey,
    );
    return path != null && PRoutes.isAppPath(path) ? path : null;
  }

  /// The analytics name of the screen [supportDestinationPath] opens.
  String? get supportScreen => content.tryGet<String>(SupportEventKeys.screen);
}
