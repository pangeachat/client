import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_container.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The one popup slot above the message input field, shared by the span card
/// and the suggestion card: as wide as the input field, and as tall as the
/// space above it, so choices are visible without scrolling (#8130). Both
/// cards size to their content inside it and wear the same chrome, so the
/// learner sees one component that changes what it holds.
class WritingAssistancePopupSlot {
  /// Used when the input field or the overlay cannot be measured — a composer
  /// torn down for a recording, or one not yet laid out.
  static const double _unmeasured = 325.0;

  /// Below this the slot stops shrinking and the card scrolls its content
  /// instead of collapsing to a few unusable lines.
  static const double _minHeight = 200.0;

  /// Clearance left between the top of the slot and the chat's app bar.
  static const double _topClearance = 16.0;

  /// The padding and border `OverlayContainer` draws, top and bottom. What is
  /// left over is the card's own.
  static const double _containerChrome = 24.0;

  final double maxWidth;
  final double maxHeight;

  const WritingAssistancePopupSlot({
    required this.maxWidth,
    required this.maxHeight,
  });

  WritingAssistancePopupSlot.above({
    required double inputWidth,
    required double spaceAboveInput,
  }) : maxWidth = inputWidth,
       maxHeight = (spaceAboveInput - kToolbarHeight - _topClearance).clamp(
         _minHeight,
         double.infinity,
       );

  factory WritingAssistancePopupSlot.measure(BuildContext context) =>
      tryMeasure(context) ??
      const WritingAssistancePopupSlot(
        maxWidth: _unmeasured,
        maxHeight: _unmeasured,
      );

  /// Null when the input field or the overlay cannot be measured.
  static WritingAssistancePopupSlot? tryMeasure(BuildContext context) {
    final inputRenderBox = MatrixState.pAnyState.getRenderBox(
      ChoreoConstants.inputTransformTargetKey,
    );
    final overlayRenderBox = OverlayUtil.overlayRenderBox(context);

    if (inputRenderBox == null ||
        !inputRenderBox.hasSize ||
        overlayRenderBox == null) {
      return null;
    }

    return WritingAssistancePopupSlot.above(
      inputWidth: inputRenderBox.size.width,
      spaceAboveInput: OverlayUtil.localOffset(
        inputRenderBox,
        overlayRenderBox,
      ).dy,
    );
  }

  /// The height the card itself may fill, inside the container's chrome.
  double get cardMaxHeight => maxHeight - _containerChrome;

  /// This slot, held to the room [constraints] leave it.
  WritingAssistancePopupSlot within(BoxConstraints constraints) =>
      WritingAssistancePopupSlot(
        maxWidth: min(maxWidth, constraints.maxWidth),
        maxHeight: min(maxHeight, constraints.maxHeight),
      );

  @override
  bool operator ==(Object other) =>
      other is WritingAssistancePopupSlot &&
      other.maxWidth == maxWidth &&
      other.maxHeight == maxHeight;

  @override
  int get hashCode => Object.hash(maxWidth, maxHeight);
}

/// The slot's container, kept the size of the slot while a card is open.
///
/// The space above the input field changes under an open card: the phone is
/// rotated, the window is resized, the keyboard comes up. A card that kept the
/// size it opened with would then be taller than its space, with its header
/// and close button pushed off the top of the screen and nothing to scroll.
/// So the slot is measured again after every change to the screen's metrics,
/// and the card is rebuilt, state kept, to fit it.
///
/// It draws the container itself, in place of the overlay's own border
/// (`addBorder: false`), because the overlay fixes that one's size when the
/// card opens.
class WritingAssistancePopupFrame extends StatefulWidget {
  /// The slot as measured when the card opened.
  final WritingAssistancePopupSlot slot;

  /// Builds the card for the height it may fill.
  final Widget Function(double cardMaxHeight) builder;

  const WritingAssistancePopupFrame({
    super.key,
    required this.slot,
    required this.builder,
  });

  @override
  State<WritingAssistancePopupFrame> createState() =>
      _WritingAssistancePopupFrameState();
}

class _WritingAssistancePopupFrameState
    extends State<WritingAssistancePopupFrame>
    with WidgetsBindingObserver {
  late WritingAssistancePopupSlot _slot = widget.slot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // The input field has its new place only once this frame is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Nothing to measure (a composer torn down for a recording): the last
      // good measurement is a better guess than the fallback box.
      final slot = WritingAssistancePopupSlot.tryMeasure(context);
      if (slot == null || slot == _slot) return;
      setState(() => _slot = slot);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The new measurement lands a frame after the screen changes. Until then
    // the card is held to the room the overlay has, so that frame does not
    // overflow.
    return LayoutBuilder(
      builder: (context, constraints) {
        final slot = _slot.within(constraints);
        return Material(
          borderOnForeground: false,
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          child: OverlayContainer(
            maxHeight: slot.maxHeight,
            maxWidth: slot.maxWidth,
            isScrollable: false,
            cardToShow: widget.builder(slot.cardMaxHeight),
          ),
        );
      },
    );
  }
}
