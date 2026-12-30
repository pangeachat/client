import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'chat_assistance_cases.dart';

/// The send button in a Medium session: the message is sent and no check is asked for.
void main() => defineChatAssistanceTests(
  send: true,
  ring: false,
  levels: [PlayLevel.medium],
);
