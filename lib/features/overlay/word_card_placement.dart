import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';

/// Where a word card opened from a tapped word goes, so it does not cover the
/// message the word is in.
///
/// This is the chat toolbar's rule, applied where the toolbar itself cannot
/// run. In chat the card sits above the selected message, [AppConfig.wordCardGap]
/// from it, in room reserved at the card's full height
/// ([AppConfig.scaledToolbarMaxHeight]). The toolbar gets that room by
/// drawing the message again inside its overlay and sliding it down when the
/// card does not fit above (`MessageSelectionPositioner`). That needs a Matrix
/// event, its timeline and the toolbar's controller. A call transcript, an
/// activity's vocab chips, the welcome tutorial's greeting and a practice
/// example have none, and the message under their card cannot be moved, so
/// the card takes the other side instead:
///
/// 1. above the message, where the whole card fits;
/// 2. else below the message, where it fits;
/// 3. else, for a message too tall for either, clear of the tapped word's own
///    line, above or below the word;
/// 4. else, on the side with more room, moved back onto the screen, which then
///    covers the word. Only a card taller than the screen half it opens into
///    gets here.
///
/// The card stays centred on the word across ([OverlayUtil.showPositionedCard]
/// clamps it to the screen edges), so it points at the word that opened it.
///
/// All rects are in the coordinates of the overlay the card opens in.
@immutable
class WordCardPlacement {
  /// Whether the card's bottom edge hangs from the word's top edge (true), or
  /// its top edge from the word's bottom edge (false).
  final bool above;

  /// How far the card is moved down from that anchor; negative is up.
  final double dy;

  const WordCardPlacement({required this.above, required this.dy});

  Alignment get targetAnchor =>
      above ? Alignment.topCenter : Alignment.bottomCenter;

  Alignment get followerAnchor =>
      above ? Alignment.bottomCenter : Alignment.topCenter;

  /// [word] is the tapped word, [message] the box to keep clear (it contains
  /// the word), [viewport] the part of the overlay a card may be drawn in, and
  /// [cardHeight] the card's full height.
  factory WordCardPlacement.resolve({
    required Rect word,
    required Rect message,
    required Rect viewport,
    required double cardHeight,
    double gap = AppConfig.wordCardGap,
  }) {
    WordCardPlacement? clearOf(Rect box) {
      if (box.top - gap - cardHeight >= viewport.top) {
        return WordCardPlacement(above: true, dy: box.top - gap - word.top);
      }
      if (box.bottom + gap + cardHeight <= viewport.bottom) {
        return WordCardPlacement(
          above: false,
          dy: box.bottom + gap - word.bottom,
        );
      }
      return null;
    }

    final placed = clearOf(message) ?? clearOf(word);
    if (placed != null) return placed;

    final roomAbove = word.top - viewport.top;
    final roomBelow = viewport.bottom - word.bottom;
    if (roomAbove >= roomBelow) {
      // The card's top on the viewport's top edge.
      return WordCardPlacement(
        above: true,
        dy: viewport.top + cardHeight - word.top,
      );
    }
    // The card's bottom on the viewport's bottom edge, unless the card is
    // taller than the viewport: then its top stays on the viewport's top, so
    // the close button is always reachable.
    final bottomOnEdge = viewport.bottom - cardHeight - word.bottom;
    final topOnEdge = viewport.top - word.bottom;
    return WordCardPlacement(
      above: false,
      dy: bottomOnEdge > topOnEdge ? bottomOnEdge : topOnEdge,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WordCardPlacement && other.above == above && other.dy == dy;

  @override
  int get hashCode => Object.hash(above, dy);

  @override
  String toString() => 'WordCardPlacement(above: $above, dy: $dy)';
}
