import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/toolbar/word_card/concealed_answer.dart';

/// The box that stands in for a hidden emoji shows a question mark in a
/// dotted outline, at the size of what it hides, and nothing of the emoji.
void main() {
  testWidgets('a hidden answer is a question mark of the given size', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: HiddenAnswerBox(size: 30))),
      ),
    );
    expect(find.text('?'), findsOneWidget);
    expect(tester.getSize(find.byType(HiddenAnswerBox)), const Size(30, 30));
    expect(find.byType(ImageFiltered), findsNothing, reason: 'no blur');
  });
}
