import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:fluffychat/widgets/matrix.dart';

/// One tappable word of a run whose word card is open: [targetId] is the
/// word's render-box id in the overlay registry, [onTap] opens its card.
typedef WordTapTarget = ({String targetId, VoidCallback onTap});

/// Invisible tap targets laid over the other words of a run while one of
/// their word cards is open, passed as the card's
/// [OverlayDisplayDetails.aboveBackdrop]. A tap on another word then opens
/// that word's card in one tap instead of first dismissing the open one
/// (Will, 2026-12-11; activity vocab, #9122). A tap anywhere else still lands
/// on the backdrop and closes the card.
///
/// The page words stay the visible ones and the only ones a screen reader
/// hears. On web with the semantics tree on, each target is a DOM element of
/// its own above the backdrop's Dismiss node with no tap action, so the
/// engine forwards the pointer events to the detector; a hole in the backdrop
/// would never see the click.
class WordTapTargets extends StatelessWidget {
  final List<WordTapTarget> targets;

  const WordTapTargets({required this.targets, super.key});

  @override
  Widget build(BuildContext context) {
    // Expanded so the stack's own bounds never reject a hit at a word's
    // position; each follower then hit-tests at its word, not at the origin.
    return SizedBox.expand(
      child: Stack(
        children: [
          for (final target in targets)
            if (MatrixState.pAnyState.getRenderBox(target.targetId)
                case final RenderBox word)
              CompositedTransformFollower(
                link: MatrixState.pAnyState
                    .layerLinkAndKey(target.targetId)
                    .link,
                showWhenUnlinked: false,
                child: Semantics(
                  container: true,
                  hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
                  excludeSemantics: true,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: target.onTap,
                      child: SizedBox.fromSize(size: word.size),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
