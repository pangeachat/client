import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'chat_assistance_cases.dart';

/// Writing assistance and the ring in a real chat: Easy is checked after a typing pause; Medium and Hard are not.
void main() => defineChatAssistanceTests(
  send: false,
  ring: true,
  levels: [PlayLevel.easy, PlayLevel.medium, PlayLevel.hard],
);
