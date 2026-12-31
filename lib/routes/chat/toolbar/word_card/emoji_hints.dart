import 'dart:math';

import 'package:flutter/foundation.dart';

/// One practice item's face-down emojis: the order they are dealt in, and
/// which are turned over. It belongs to the item, not to the word card, so
/// closing the card and opening it again neither deals anew nor charges twice.
class EmojiDeal {
  EmojiDeal({int? seed}) : _seed = seed ?? Random().nextInt(1 << 31);

  final int _seed;
  final Set<String> _turned = {};

  /// [emojis] as dealt. Shuffled, because an answer choice shows its word's
  /// first emoji: in the word's own order the first card would be the match.
  List<String> inOrder(List<String> emojis) =>
      [...emojis]..shuffle(Random(_seed));

  bool isTurned(String emoji) => _turned.contains(emoji);

  /// Turns [emoji] face up. False when it already was.
  bool turn(String emoji) => _turned.add(emoji);
}

/// A practice item's [EmojiDeal], and what to do when a card is turned over:
/// each turn is a hint (practice-exercises.instructions.md, "Hints").
@immutable
class EmojiHints {
  final EmojiDeal deal;
  final VoidCallback onTurn;

  const EmojiHints({required this.deal, required this.onTurn});
}
