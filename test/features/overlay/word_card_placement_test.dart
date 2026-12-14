import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/overlay/word_card_placement.dart';

/// The placement rule alone, in overlay coordinates. The card's rect is worked
/// out from the anchors the way [CompositedTransformFollower] lays it out.
void main() {
  const gap = AppConfig.wordCardGap;
  const card = 250.0;
  const phone = Rect.fromLTWH(0, 0, 390, 844);

  Rect cardRect(WordCardPlacement p, Rect word) {
    if (p.above) {
      final bottom = word.top + p.dy;
      return Rect.fromLTRB(word.left, bottom - card, word.right, bottom);
    }
    final top = word.bottom + p.dy;
    return Rect.fromLTRB(word.left, top, word.right, top + card);
  }

  // A one-line message: the word is inside the bubble with its padding.
  Rect bubbleAt(double top, {double height = 40}) =>
      Rect.fromLTWH(20, top, 300, height);
  Rect wordIn(Rect bubble, {double lineTop = 8}) =>
      Rect.fromLTWH(60, bubble.top + lineTop, 40, 24);

  group('a message with room above', () {
    final message = bubbleAt(500);
    final word = wordIn(message);
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card,
    );

    test('opens above the whole message with the chat gap', () {
      expect(p.above, isTrue);
      expect(cardRect(p, word).bottom, message.top - gap);
    });

    test('anchors on the word so it follows it when the page scrolls', () {
      expect(p.targetAnchor, Alignment.topCenter);
      expect(p.followerAnchor, Alignment.bottomCenter);
    });
  });

  test('a message near the top opens below the whole message', () {
    final message = bubbleAt(120, height: 90);
    final word = wordIn(message, lineTop: 50); // second line
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card,
    );
    expect(p.above, isFalse);
    expect(cardRect(p, word).top, message.bottom + gap);
    expect(p.targetAnchor, Alignment.bottomCenter);
    expect(p.followerAnchor, Alignment.topCenter);
  });

  test('a message at the very bottom opens above it', () {
    final message = bubbleAt(phone.bottom - 44);
    final word = wordIn(message);
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card,
    );
    expect(p.above, isTrue);
    expect(cardRect(p, word).bottom, message.top - gap);
  });

  test('exactly enough room above still opens above', () {
    final message = bubbleAt(card + gap);
    final word = wordIn(message);
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card,
    );
    expect(p.above, isTrue);
    expect(cardRect(p, word).top, 0);
  });

  test('the safe area at the top counts as no room', () {
    final message = bubbleAt(card + gap);
    final word = wordIn(message);
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: Rect.fromLTRB(0, 47, 390, 844 - 34),
      cardHeight: card,
    );
    expect(p.above, isFalse);
    expect(cardRect(p, word).top, message.bottom + gap);
  });

  test('the keyboard at the bottom counts as no room', () {
    final message = bubbleAt(150);
    final word = wordIn(message);
    final p = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: const Rect.fromLTRB(0, 0, 390, 400), // keyboard below 400
      cardHeight: card,
    );
    // Neither side of the message fits (150 above, 206 below), nor either
    // side of the word, so the card takes the bigger side and stays on screen.
    final r = cardRect(p, word);
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.bottom, lessThanOrEqualTo(400));
  });

  group('a message too tall for the card on either side', () {
    // Fills most of a short landscape phone.
    const viewport = Rect.fromLTWH(0, 0, 844, 390);
    final message = const Rect.fromLTWH(20, 30, 500, 340);

    test('a word low in it opens above its own line', () {
      final word = Rect.fromLTWH(60, 300, 40, 24);
      final p = WordCardPlacement.resolve(
        word: word,
        message: message,
        viewport: viewport,
        cardHeight: card,
      );
      expect(p.above, isTrue);
      expect(cardRect(p, word).bottom, word.top - gap);
    });

    test('a word high in it opens below its own line', () {
      final word = Rect.fromLTWH(60, 40, 40, 24);
      final p = WordCardPlacement.resolve(
        word: word,
        message: message,
        viewport: viewport,
        cardHeight: card,
      );
      expect(p.above, isFalse);
      expect(cardRect(p, word).top, word.bottom + gap);
    });

    test('a word in the middle stays fully on screen', () {
      final word = Rect.fromLTWH(60, 180, 40, 24);
      final p = WordCardPlacement.resolve(
        word: word,
        message: message,
        viewport: viewport,
        cardHeight: card,
      );
      final r = cardRect(p, word);
      expect(r.top, greaterThanOrEqualTo(viewport.top));
      expect(r.bottom, lessThanOrEqualTo(viewport.bottom));
      // 180 above the word, 186 below: the bigger side.
      expect(p.above, isFalse);
    });
  });

  group('a card taller than the room on both sides of the word', () {
    const viewport = Rect.fromLTWH(0, 0, 390, 400);
    for (final wordTop in [100.0, 180.0, 260.0]) {
      test('word at $wordTop stays on screen on the bigger side', () {
        final word = Rect.fromLTWH(60, wordTop, 40, 24);
        final p = WordCardPlacement.resolve(
          word: word,
          message: word.inflate(8),
          viewport: viewport,
          cardHeight: card,
        );
        final roomAbove = word.top - viewport.top;
        final roomBelow = viewport.bottom - word.bottom;
        expect(p.above, roomAbove >= roomBelow);
        final r = cardRect(p, word);
        expect(r.top, greaterThanOrEqualTo(viewport.top));
        expect(r.bottom, lessThanOrEqualTo(viewport.bottom));
      });
    }
  });

  test('a card taller than the whole screen keeps its top on screen', () {
    const viewport = Rect.fromLTWH(0, 0, 390, 200);
    final word = const Rect.fromLTWH(60, 150, 40, 24);
    for (final placeBelow in [false, true]) {
      final w = placeBelow ? word.translate(0, -120) : word;
      final p = WordCardPlacement.resolve(
        word: w,
        message: w,
        viewport: viewport,
        cardHeight: card,
      );
      expect(cardRect(p, w).top, viewport.top);
    }
  });

  test('a bigger card (large device text) moves below sooner', () {
    final message = bubbleAt(300);
    final word = wordIn(message);
    final small = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card,
    );
    final large = WordCardPlacement.resolve(
      word: word,
      message: message,
      viewport: phone,
      cardHeight: card * 2,
    );
    expect(small.above, isTrue);
    expect(large.above, isFalse);
    expect(cardRect(large, word).top, message.bottom + gap);
  });
}
