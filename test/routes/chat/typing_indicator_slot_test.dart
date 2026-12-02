import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/typing_indicators.dart';

/// #9928: the typing indicator is a row of the reversed message list. Its
/// height used to follow the typing state, so every message moved each time
/// someone started or stopped typing. The slot must keep one height, and the
/// messages above it must stay where they are.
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
}
