import 'dart:developer';
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/features/overlay/centered_overlay_widget.dart';
import 'package:fluffychat/features/overlay/overlay_container.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/features/overlay/overlay_keyboard_modal.dart';
import 'package:fluffychat/features/overlay/overlay_position.dart';
import 'package:fluffychat/features/overlay/top_overlay_widget.dart';
import 'package:fluffychat/features/overlay/transparent_backdrop.dart';
import '../../pangea/common/utils/error_handler.dart';
import '../../widgets/matrix.dart';

class OverlayUtil {
  static bool showOverlay({
    required BuildContext context,
    required Widget child,
    required OverlayDisplayDetails displayDetails,
  }) {
    try {
      if (displayDetails.closePrevOverlay) {
        MatrixState.pAnyState.closeOverlay();
      }

      // Stop taps on the card from reaching whatever sits behind the overlay
      // (#8181). Two separate hit-test paths have to be closed:
      //
      // * `hitTestBehavior: opaque` covers web with the semantics tree on
      //   (staging forces it via ENABLE_SEMANTICS). There, a click lands on a
      //   `flt-semantics` DOM element, not on Flutter's hit test — the card is
      //   inert decoration and publishes no tappable node, so the click hits
      //   the *message's* tappable node underneath and opens its toolbar. This
      //   makes the card's own node accept pointer events; the engine z-orders
      //   it above the message by paint order. Same tool `ModalRoute` uses.
      // * The opaque `Listener` covers the framework hit test (mobile, and web
      //   without semantics) for cards that aren't opaque on their own, e.g.
      //   `addBorder: false`. It joins no gesture arena, so the card's own
      //   buttons keep working.
      //
      // Both sit inside the positioning widgets below so the absorbing area
      // follows the card, not the overlay's origin.
      final Widget pointerChild = displayDetails.blockPointerThrough
          ? Semantics(
              container: true,
              hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
              child: Listener(behavior: HitTestBehavior.opaque, child: child),
            )
          : child;

      // Around the content only, not the backdrop: the backdrop's Dismiss
      // control would otherwise be an invisible stop in the Tab cycle, and
      // Escape already does its job for the keyboard.
      final Widget positionedChild = displayDetails.keyboardModal
          ? OverlayKeyboardModal(
              onDismiss: () => _dismiss(displayDetails),
              child: pointerChild,
            )
          : pointerChild;

      final OverlayEntry entry = OverlayEntry(
        builder: (_) => BlockSemantics(
          blocking: displayDetails.blockSemantics,
          // One full-screen node for the whole overlay. Left loose, its parts
          // become siblings of the page's node and the framework sorts them
          // together by position, which can reorder the page's node on open
          // or close. On web that moves its DOM element; the browser zeroes
          // the scrollTop of every scroller inside, and a scrolled list's
          // click areas sit one scroll offset out of place (#9594).
          child: Semantics(
            container: true,
            child: Stack(
              children: [
                if (displayDetails.backDropToDismiss)
                  IgnorePointer(
                    ignoring: displayDetails.ignorePointer,
                    // IgnorePointer covers Flutter's hit test and strips the
                    // backdrop's semantic tap, but not the DOM: see
                    // TransparentBackdrop.ignoresPointer (#8903).
                    child: TransparentBackdrop(
                      backgroundColor: displayDetails.backgroundColor,
                      onDismiss: displayDetails.onDismiss,
                      blurBackground: displayDetails.blurBackground,
                      ignoresPointer: displayDetails.ignorePointer,
                    ),
                  ),
                // Above the backdrop, below the content — see
                // OverlayDisplayDetails.aboveBackdrop.
                if (displayDetails.aboveBackdrop != null)
                  displayDetails.aboveBackdrop!,
                switch (displayDetails) {
                  TransformOverlayDisplayDetails(
                    transformTargetId: final targetId,
                    targetAnchor: final targetAnchor,
                    followerAnchor: final followerAnchor,
                    offset: final offset,
                  ) =>
                    CompositedTransformFollower(
                      targetAnchor: targetAnchor,
                      followerAnchor: followerAnchor,
                      link: MatrixState.pAnyState
                          .layerLinkAndKey(targetId)
                          .link,
                      showWhenUnlinked: false,
                      offset: offset ?? Offset.zero,
                      child: positionedChild,
                    ),
                  CenteredOverlayDisplayDetails() => CenteredOverlayWidget(
                    child: positionedChild,
                  ),
                  TopOverlayDisplayDetails() => TopOverlayWidget(
                    child: positionedChild,
                  ),
                },
              ],
            ),
          ),
        ),
      );

      return MatrixState.pAnyState.openOverlay(
        entry,
        context,
        overlayKey: displayDetails.overlayKey,
        canPop: displayDetails.canPop,
        rootOverlay: displayDetails.rootOverlay,
        bypassBlockingOverlays: displayDetails.bypassBlockingOverlays,
        // Back closes what a tap outside closes, and a card that takes taps.
        onBack:
            displayDetails.blockPointerThrough ||
                displayDetails.backDropToDismiss &&
                    !displayDetails.ignorePointer
            ? () => _dismiss(displayDetails)
            : null,
      );
    } catch (err, stack) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(e: err, s: stack, data: {});
      return false;
    }
  }

  static void _dismiss(OverlayDisplayDetails displayDetails) {
    displayDetails.onDismiss?.call();
    MatrixState.pAnyState.closeOverlay(displayDetails.overlayKey);
  }

  /// Whether an overlay entry was actually inserted. Every exit below is a
  /// silent one — an unmeasurable target, a caught exception, a [showOverlay]
  /// that declined — so a caller that tracks "a card is up" has no other way
  /// to tell an opened card from one that never mounted (#8980).
  static bool showPositionedCard({
    required BuildContext context,
    required Widget cardToShow,
    required PositionedOverlayDisplayDetails displayDetails,
    OverlayPosition? overlayPosition,
  }) {
    try {
      final targetRenderBox = MatrixState.pAnyState.getRenderBox(
        displayDetails.transformTargetId,
      );

      final parentRenderBox = overlayRenderBox(context);

      if (parentRenderBox == null || targetRenderBox == null) {
        debugPrint("Cannot get renderbox for parent overlay or target");
        return false;
      }

      const horizontalPadding = 10.0;

      final targetSize = targetRenderBox.size;
      final targetOffset = localOffset(targetRenderBox, parentRenderBox);

      final midpoint = targetOffset.dx + (targetSize.width / 2);
      final leftEdge = midpoint - (displayDetails.maxWidth / 2);
      final rightEdge = midpoint + (displayDetails.maxWidth / 2);

      final minLeft = horizontalPadding;
      final maxRight = parentRenderBox.size.width - horizontalPadding;

      double dx = 0;

      if (leftEdge < minLeft) {
        dx = minLeft - leftEdge;
      } else if (rightEdge > maxRight) {
        dx = maxRight - rightEdge;
      }

      final offset = Offset(dx, 0);
      final Widget child = displayDetails.addBorder
          ? Material(
              borderOnForeground: false,
              color: Colors.transparent,
              clipBehavior: Clip.antiAlias,
              child: OverlayContainer(
                cardToShow: cardToShow,
                maxHeight: displayDetails.maxHeight,
                maxWidth: displayDetails.maxWidth,
                isScrollable: displayDetails.isScrollable,
              ),
            )
          : cardToShow;

      final hasTopOverflow =
          (displayDetails.maxHeight + kToolbarHeight) > targetOffset.dy;

      final targetAnchor =
          overlayPosition?.targetAnchor ??
          (hasTopOverflow ? Alignment.bottomCenter : Alignment.topCenter);

      final followerAnchor =
          overlayPosition?.followerAnchor ??
          (hasTopOverflow ? Alignment.topCenter : Alignment.bottomCenter);

      return showOverlay(
        context: context,
        child: child,
        displayDetails: displayDetails.copyWith(
          offset: offset,
          targetAnchor: targetAnchor,
          followerAnchor: followerAnchor,
        ),
      );
    } catch (err, stack) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(e: err, s: stack, data: {});
      return false;
    }
  }

  static RenderBox? overlayRenderBox(BuildContext context) {
    final renderBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;

    if (renderBox == null || !renderBox.hasSize) return null;
    return renderBox;
  }

  static Offset localOffset(
    RenderBox targetRenderBox,
    RenderBox parentRenderBox,
  ) =>
      parentRenderBox.globalToLocal(targetRenderBox.localToGlobal(Offset.zero));
}
