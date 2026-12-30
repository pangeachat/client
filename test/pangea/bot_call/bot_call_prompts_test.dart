import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/bot_call/bot_call_prompts.dart';

/// "Say that again" is the line itself, slowly: the reply is a reader given
/// only the line, with no scene and no conversation, so it has nothing to
/// answer in character.
void main() {
  test('the reader reads the user\'s message word for word, slowly and '
      'clearly, and says nothing else', () {
    expect(BotCallPrompts.reader, contains('word for word'));
    expect(BotCallPrompts.reader, contains('slowly and clearly'));
    expect(BotCallPrompts.reader, contains('Say nothing else'));
    expect(BotCallPrompts.readerInput('Do you want a vegetarian boxty?'), [
      {
        'type': 'message',
        'role': 'user',
        'content': [
          {'type': 'input_text', 'text': 'Do you want a vegetarian boxty?'},
        ],
      },
    ]);
  });
}
