import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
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

  // A reply longer than the box used to lose its first lines for good
  // (#10024): it still follows its latest words, and now scrolls back.
  testWidgets('a line longer than the box shows its end, and scrolls back to '
      'its start', (tester) async {
    final caption = ValueNotifier<BotCaption?>(null);
    await tester.pumpWidget(host(caption, visible: true));
    final line = 'Primero. ${List.filled(60, 'palabra').join(' ')} Fin.';
    caption.value = BotCaption(0, line);
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(BotCallCaptions));
    Rect text() => tester.getRect(find.text(line));
    expect(text().height, greaterThan(box.height));
    expect(text().bottom, moreOrLessEquals(box.bottom));
    expect(text().top, lessThan(box.top));

    await tester.drag(find.byType(BotCallCaptions), Offset(0, text().height));
    await tester.pumpAndSettle();
    expect(text().top, moreOrLessEquals(box.top));

    // Scrolled back, the words being read hold their place as the bot goes on.
    final longer = '$line ${List.filled(30, 'más').join(' ')}';
    caption.value = BotCaption(0, longer);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text(longer)).top, moreOrLessEquals(box.top));
  });

  testWidgets('with captions off, no line shows', (tester) async {
    final caption = ValueNotifier<BotCaption?>(const BotCaption(0, 'Hola'));
    await tester.pumpWidget(host(caption, visible: false));
    await tester.pumpAndSettle();
    expect(find.text('Hola'), findsNothing);
  });

  // iOS Reduce Motion reaches Flutter only as an accessibility feature, not
  // through MediaQuery (#10243).
  testWidgets('a new line appears without a fade under iOS Reduce Motion, and '
      'fades again once it is off', (tester) async {
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    Duration fade() =>
        tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration;

    final caption = ValueNotifier<BotCaption?>(null);
    await tester.pumpWidget(host(caption, visible: true));
    expect(fade(), FluffyThemes.animationDuration);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await tester.pump();
    expect(fade(), Duration.zero);

    caption.value = const BotCaption(0, 'Hola');
    await tester.pump();
    expect(find.text('Hola'), findsOneWidget);
    expect(
      tester
          .widgetList<FadeTransition>(
            find.ancestor(
              of: find.text('Hola'),
              matching: find.byType(FadeTransition),
            ),
          )
          .every((f) => f.opacity.value == 1),
      isTrue,
      reason: 'the line is fully shown in its first frame',
    );

    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pump();
    expect(fade(), FluffyThemes.animationDuration);
  });
}
