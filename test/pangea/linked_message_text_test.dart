import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/routes/chat/linked_message_text.dart';

void main() {
  testWidgets('shows the text in its colours, scaled with the device setting', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: LinkedMessageText(
              'See https://example.com today',
              textColor: Colors.black,
              linkColor: Colors.blue,
            ),
          ),
        ),
      ),
    );

    final text = tester.widget<RichText>(find.byType(RichText));
    expect(text.textScaler.scale(10), 20);

    final styles = <String, TextStyle?>{};
    text.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) {
        styles[span.text!] = span.style;
      }
      return true;
    });
    final link = styles.entries.firstWhere((e) => e.key.contains('example'));
    expect(link.value?.color, Colors.blue);
    expect(link.value?.decoration, TextDecoration.underline);
    expect(link.value?.fontSize, AppConfig.messageFontSize);
    expect(styles.keys.join(), 'See https://example.com today');
  });
}
