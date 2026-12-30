import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/features/overlay/overlay_position.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_assistance_popup_slot.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// #9074 — the span card and the suggestion card share one slot above the
/// input field, so they are measured by one rule instead of each carrying its
/// own hardcoded box.
void main() {
  test('the slot is as wide as the input field', () {
    final slot = WritingAssistancePopupSlot.above(
      inputWidth: 412.0,
      spaceAboveInput: 600.0,
    );

    expect(slot.maxWidth, 412.0);
  });

  test('the slot takes the space above the input, under the app bar', () {
    final slot = WritingAssistancePopupSlot.above(
      inputWidth: 412.0,
      spaceAboveInput: 600.0,
    );

    expect(slot.maxHeight, 600.0 - kToolbarHeight - 16.0);
  });

  test('a cramped chat still gets a usable slot', () {
    // On a short window the space above the input runs out; the card scrolls
    // its content rather than collapsing to a few unusable lines.
    final slot = WritingAssistancePopupSlot.above(
      inputWidth: 320.0,
      spaceAboveInput: 120.0,
    );

    expect(slot.maxHeight, 200.0);
  });

  test("the card's own height leaves room for the container's chrome", () {
    const slot = WritingAssistancePopupSlot(maxWidth: 412.0, maxHeight: 500.0);

    // OverlayContainer's 10px padding and 2px border, top and bottom.
    expect(slot.cardMaxHeight, 500.0 - 24.0);
  });

  // A card that keeps the size it opened with is taller than its space once
  // the screen gets shorter under it (a rotated phone, a resized window), and
  // its header is pushed off the top with nothing to scroll.
  testWidgets('an open card is resized when the screen changes', (
    tester,
  ) async {
    const targetId = ChoreoConstants.inputTransformTargetKey;
    const cardKey = ValueKey('card');
    const inputHeight = 48.0;
    MatrixState.pAnyState = PangeaAnyState();

    Future<void> setScreen(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.reset);
    await setScreen(const Size(400, 800));

    void open(BuildContext context) {
      final slot = WritingAssistancePopupSlot.measure(context);
      OverlayUtil.showPositionedCard(
        context: context,
        cardToShow: WritingAssistancePopupFrame(
          slot: slot,
          // Bigger than any screen here, so it always fills what it is given.
          builder: (cardMaxHeight) => ConstrainedBox(
            key: cardKey,
            constraints: BoxConstraints(maxHeight: cardMaxHeight),
            child: const SizedBox(height: 2000, width: double.infinity),
          ),
        ),
        displayDetails: PositionedOverlayDisplayDetails(
          overlayKey: 'card',
          maxHeight: slot.maxHeight,
          maxWidth: slot.maxWidth,
          addBorder: false,
          transformTargetId: targetId,
          ignorePointer: true,
          blockPointerThrough: true,
          isScrollable: false,
        ),
        overlayPosition: OverlayPosition.above,
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Stack(
              children: [
                Positioned(
                  bottom: 0,
                  left: 20,
                  right: 20,
                  child: CompositedTransformTarget(
                    link: MatrixState.pAnyState.layerLinkAndKey(targetId).link,
                    child: SizedBox(
                      key: MatrixState.pAnyState.layerLinkAndKey(targetId).key,
                      height: inputHeight,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  child: TextButton(
                    onPressed: () => open(context),
                    child: const Text('open'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // The localizations load on the first frame.
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    WritingAssistancePopupSlot slotFor(Size screen) =>
        WritingAssistancePopupSlot.above(
          inputWidth: screen.width - 40,
          spaceAboveInput: screen.height - inputHeight,
        );

    Size frameSize() =>
        tester.getSize(find.byType(WritingAssistancePopupFrame));

    final tall = slotFor(const Size(400, 800));
    expect(frameSize(), Size(tall.maxWidth, tall.maxHeight));
    expect(tester.getSize(find.byKey(cardKey)).height, tall.cardMaxHeight);

    // Rotated: shorter and wider.
    await setScreen(const Size(800, 400));
    final short = slotFor(const Size(800, 400));
    expect(short.maxHeight, lessThan(tall.maxHeight));
    expect(frameSize(), Size(short.maxWidth, short.maxHeight));
    expect(tester.getSize(find.byKey(cardKey)).height, short.cardMaxHeight);
    expect(
      tester.getTopLeft(find.byType(WritingAssistancePopupFrame)).dy,
      greaterThanOrEqualTo(0),
    );

    // And back: the card gets its room back.
    await setScreen(const Size(400, 800));
    expect(frameSize(), Size(tall.maxWidth, tall.maxHeight));
  });
}
