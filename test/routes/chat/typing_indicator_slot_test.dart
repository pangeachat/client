import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/typing_indicators.dart';

/// #9928: the typing indicator used to be a row of the reversed message list
/// whose height followed the typing state, so every message moved each time
/// someone started or stopped typing. The chat now draws the slot over the
/// foot of the timeline, and only while the timeline is at its bottom.
Widget _host({required bool typing}) {
  return MaterialApp(
    home: ListView(
      reverse: true,
      children: [
        TypingIndicatorSlot(
          indicator: typing ? const Text('typing', key: Key('dots')) : null,
        ),
        const SizedBox(height: 40, child: Text('latest message')),
      ],
    ),
  );
}

void main() {
  testWidgets('typing state does not move the messages above the slot', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: false));
    final slotHeight = tester.getSize(find.byType(TypingIndicatorSlot)).height;
    final messageTop = tester.getTopLeft(find.text('latest message')).dy;
    expect(slotHeight, TypingIndicatorSlot.height);
    expect(find.byKey(const Key('dots')), findsNothing);

    await tester.pumpWidget(_host(typing: true));
    // Mid-transition and settled: the slot never changes height.
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(TypingIndicatorSlot)).height, slotHeight);
    expect(tester.getTopLeft(find.text('latest message')).dy, messageTop);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dots')), findsOneWidget);
    expect(tester.getSize(find.byType(TypingIndicatorSlot)).height, slotHeight);
    expect(tester.getTopLeft(find.text('latest message')).dy, messageTop);

    await tester.pumpWidget(_host(typing: false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(find.text('latest message')).dy, messageTop);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dots')), findsNothing);
    expect(tester.getSize(find.byType(TypingIndicatorSlot)).height, slotHeight);
    expect(tester.getTopLeft(find.text('latest message')).dy, messageTop);
  });

  testWidgets('the timeline counts as at the bottom only when not scrolled', (
    tester,
  ) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    expect(TypingIndicatorSlot.isScrolledToBottom(scrollController), isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          reverse: true,
          controller: scrollController,
          children: [
            for (var i = 0; i < 40; i++)
              SizedBox(height: 40, child: Text('message $i')),
          ],
        ),
      ),
    );
    expect(TypingIndicatorSlot.isScrolledToBottom(scrollController), isTrue);

    scrollController.jumpTo(1);
    expect(TypingIndicatorSlot.isScrolledToBottom(scrollController), isFalse);

    scrollController.jumpTo(0);
    expect(TypingIndicatorSlot.isScrolledToBottom(scrollController), isTrue);
  });
}
