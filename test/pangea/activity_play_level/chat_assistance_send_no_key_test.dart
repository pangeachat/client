import 'chat_assistance_cases.dart';

/// A session with no play_level key is checked on send, as Easy is.
void main() =>
    defineChatAssistanceTests(send: true, ring: false, levels: [null]);
