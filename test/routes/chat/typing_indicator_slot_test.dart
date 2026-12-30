import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/typing_indicators.dart';

/// The typing indicator is the bottom row of the reversed message list.
///
/// At the live end its row opens when someone types, sliding the messages up
/// so the indicator never covers the latest one (#9987), and closes when they
/// stop. Once the learner has scrolled up at all, the row keeps its height, so
/// typing never moves the messages they are reading (#9928).
Widget _host({required bool typing, required bool atLiveEnd}) {
  return MaterialApp(
    home: ListView(
      reverse: true,
      children: [
        TypingIndicatorSlot(
          atLiveEnd: atLiveEnd,
          indicator: typing ? const Text('typing', key: Key('dots')) : null,
        ),
        const SizedBox(height: 40, child: Text('latest message')),
      ],
    ),
  );
}

double _slotHeight(WidgetTester tester) => tester
    .getSize(find.byType(TypingIndicatorSlot, skipOffstage: false))
    .height;

double _messageBottom(WidgetTester tester) =>
    tester.getBottomLeft(find.text('latest message')).dy;

void main() {
  testWidgets('at the live end, typing slides the messages up to make room', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: false, atLiveEnd: true));
    expect(_slotHeight(tester), 0);
    final restingBottom = _messageBottom(tester);

    await tester.pumpWidget(_host(typing: true, atLiveEnd: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dots')), findsOneWidget);
    expect(_slotHeight(tester), TypingIndicatorSlot.height);
    // The indicator sits wholly below the latest message, not over it.
    expect(_messageBottom(tester), restingBottom - TypingIndicatorSlot.height);
    expect(
      tester.getTopLeft(find.byType(TypingIndicatorSlot)).dy,
      greaterThanOrEqualTo(_messageBottom(tester)),
    );

    await tester.pumpWidget(_host(typing: false, atLiveEnd: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dots')), findsNothing);
    expect(_slotHeight(tester), 0);
    expect(_messageBottom(tester), restingBottom);
  });

  testWidgets('scrolled up, typing starting does not move the messages', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: false, atLiveEnd: false));
    final restingBottom = _messageBottom(tester);

    await tester.pumpWidget(_host(typing: true, atLiveEnd: false));
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), 0);
    expect(_messageBottom(tester), restingBottom);

    // Back at the live end the row opens.
    await tester.pumpWidget(_host(typing: true, atLiveEnd: true));
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), TypingIndicatorSlot.height);
    expect(find.byKey(const Key('dots')), findsOneWidget);
  });

  testWidgets('scrolled up, typing stopping does not move the messages', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: true, atLiveEnd: true));
    await tester.pumpAndSettle();
    final openBottom = _messageBottom(tester);

    await tester.pumpWidget(_host(typing: true, atLiveEnd: false));
    await tester.pumpWidget(_host(typing: false, atLiveEnd: false));
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), TypingIndicatorSlot.height);
    expect(find.byKey(const Key('dots')), findsNothing);
    expect(_messageBottom(tester), openBottom);

    // Back at the live end the empty row closes.
    await tester.pumpWidget(_host(typing: false, atLiveEnd: true));
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), 0);
  });

  testWidgets('scrolling up partway through opening stops the row there', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: false, atLiveEnd: true));
    await tester.pumpWidget(_host(typing: true, atLiveEnd: true));
    await tester.pump(const Duration(milliseconds: 60));
    final partHeight = _slotHeight(tester);
    expect(partHeight, greaterThan(0));
    expect(partHeight, lessThan(TypingIndicatorSlot.height));

    await tester.pumpWidget(_host(typing: true, atLiveEnd: false));
    final readingBottom = _messageBottom(tester);
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), partHeight);
    expect(_messageBottom(tester), readingBottom);
  });

  testWidgets('scrolling up partway through closing stops the row there', (
    tester,
  ) async {
    await tester.pumpWidget(_host(typing: true, atLiveEnd: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_host(typing: false, atLiveEnd: true));
    await tester.pump(const Duration(milliseconds: 60));
    final partHeight = _slotHeight(tester);
    expect(partHeight, greaterThan(0));
    expect(partHeight, lessThan(TypingIndicatorSlot.height));

    await tester.pumpWidget(_host(typing: false, atLiveEnd: false));
    final readingBottom = _messageBottom(tester);
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), partHeight);
    expect(_messageBottom(tester), readingBottom);
  });

  testWidgets('a row held open keeps its height when scrolled far away', (
    tester,
  ) async {
    Widget longHost({required bool typing, required bool atLiveEnd}) =>
        MaterialApp(
          home: ListView(
            reverse: true,
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            children: [
              TypingIndicatorSlot(
                atLiveEnd: atLiveEnd,
                indicator: typing ? const Text('typing') : null,
              ),
              for (var i = 0; i < 100; i++)
                SizedBox(height: 40, child: Text('message $i')),
            ],
          ),
        );
    await tester.pumpWidget(longHost(typing: true, atLiveEnd: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(longHost(typing: false, atLiveEnd: false));
    // Far enough that the row leaves the list's cache, then back near it.
    await tester.drag(find.byType(ListView), const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1990));
    await tester.pumpAndSettle();
    expect(_slotHeight(tester), TypingIndicatorSlot.height);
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
