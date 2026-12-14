import 'chat_assistance_cases.dart';

/// A session made before the choice existed is checked after a typing pause, as Easy is, and has the ring.
void main() =>
    defineChatAssistanceTests(send: false, ring: true, levels: [null]);
