import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'chat_assistance_cases.dart';

/// A Hard session is played by call: its chat has no composer to send from.
void main() => defineChatAssistanceTests(
  send: true,
  ring: false,
  levels: [PlayLevel.hard],
);
