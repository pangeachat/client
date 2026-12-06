import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'chat_assistance_cases.dart';

/// The send button in a real chat: an Easy session is checked first, then sent.
void main() => defineChatAssistanceTests(
  send: true,
  ring: false,
  levels: [PlayLevel.easy],
);
