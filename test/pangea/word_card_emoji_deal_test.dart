import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';

void main() {
  const emojis = ['🎈', '🎉', '🎁', '🎀', '🎊'];

  test('a deal keeps one order, and holds every emoji', () {
    final deal = EmojiDeal();
    final dealt = deal.inOrder(emojis);
    expect(dealt, unorderedEquals(emojis));
    expect(deal.inOrder(emojis), dealt);
  });

  test('the answer is not always dealt first', () {
    final firsts = {
      for (var seed = 0; seed < 50; seed++)
        EmojiDeal(seed: seed).inOrder(emojis).first,
    };
    expect(firsts.length, greaterThan(1));
  });

  test('an emoji turns over once', () {
    final deal = EmojiDeal();
    expect(deal.turn('🎈'), isTrue);
    expect(deal.turn('🎈'), isFalse);
    expect(deal.isTurned('🎈'), isTrue);
    expect(deal.isTurned('🎉'), isFalse);
  });
}
