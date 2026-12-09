import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/bot_call/bot_call_captions.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';

void main() {
  Widget host(ValueNotifier<BotCaption?> caption, {required bool visible}) =>
      MaterialApp(
        home: Scaffold(
          body: BotCallCaptions(caption: caption, visible: visible),
        ),
      );

  testWidgets('with captions on, the bot line shows and grows', (tester) async {
    final caption = ValueNotifier<BotCaption?>(null);
    await tester.pumpWidget(host(caption, visible: true));
    caption.value = const BotCaption(0, 'Hola');
    await tester.pumpAndSettle();
    expect(find.text('Hola'), findsOneWidget);
    final height = tester.getSize(find.byType(BotCallCaptions)).height;

    caption.value = const BotCaption(0, 'Hola, ¿cómo estás hoy?');
    await tester.pumpAndSettle();
    expect(find.text('Hola, ¿cómo estás hoy?'), findsOneWidget);
    expect(
      tester.getSize(find.byType(BotCallCaptions)).height,
      height,
      reason: 'the caption box holds its height as the line grows',
    );
  });

  testWidgets('with captions off, no line shows', (tester) async {
    final caption = ValueNotifier<BotCaption?>(const BotCaption(0, 'Hola'));
    await tester.pumpWidget(host(caption, visible: false));
    await tester.pumpAndSettle();
    expect(find.text('Hola'), findsNothing);
  });
}
