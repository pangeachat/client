import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/toolbar/word_card/concealed_answer.dart';

/// The practised word's card hides its meaning, and its emojis until the
/// learner asks for them: a hidden part is blurred, takes no taps and says
/// nothing to a screen reader.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );

  testWidgets('a hidden part is blurred, untappable and silent', (
    tester,
  ) async {
    var tapped = false;
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      ConcealedAnswer(
        child: TextButton(
          onPressed: () => tapped = true,
          child: const Text('to exist'),
        ),
      ),
    );

    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(IconButton), findsNothing, reason: 'no reveal');
    expect(find.bySemanticsLabel('to exist'), findsNothing);
    await tester.tap(find.text('to exist'), warnIfMissed: false);
    expect(tapped, isFalse);
    handle.dispose();
  });

  testWidgets('the eye button reveals a revealable part', (tester) async {
    await pump(
      tester,
      const ConcealedAnswer(revealLabel: 'Show emojis', child: Text('🏠')),
    );

    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.tap(find.byTooltip('Show emojis'));
    await tester.pump();
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.text('🏠'), findsOneWidget);
  });
}
