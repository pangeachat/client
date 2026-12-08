import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/bot_call/bot_call_prompts.dart';

/// "Say that again" is the line itself, slowly: the instruction leaves the
/// model no room for a preface or a comment.
void main() {
  test('the repeat instruction asks for only the line, from its first word '
      'to its last, slowly and clearly', () {
    final prompt = BotCallPrompts.repeat('Do you want a vegetarian boxty?');
    expect(prompt, endsWith('"Do you want a vegetarian boxty?"'));
    expect(prompt, contains('slowly and clearly'));
    expect(prompt, contains('Start immediately with their first word'));
    expect(prompt, contains('stop after their last word'));
    expect(prompt, contains('no introduction, no comment'));
  });
}
