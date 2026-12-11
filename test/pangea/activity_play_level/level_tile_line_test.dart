import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';

void main() {
  // The walkthrough that explains the levels shows once; the tile's own line
  // is what a learner has every time after that.
  testWidgets('each level tile says what the level is, and fits a phone', (
    tester,
  ) async {
    // The test font is about twice as wide as the app's, so this width
    // stands for a narrow phone.
    tester.view.physicalSize = const Size(480, 140);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            height: 84,
            child: PlayLevelChoices(levels: PlayLevel.values, onChosen: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A tile too small for its text would report an overflow here.
    expect(tester.takeException(), isNull);
    final l10n = L10n.of(tester.element(find.byType(PlayLevelChoices)));
    final nameTops = <double>{};
    for (final level in PlayLevel.values) {
      final tile = find.widgetWithText(ElevatedButton, level.title(l10n));
      final line = find.descendant(
        of: tile,
        matching: find.text(level.tileLine(l10n)),
      );
      expect(line, findsOneWidget);
      // On one line, so the three names stay level with each other.
      expect(
        tester.getSize(line).height,
        lessThan(2 * tester.widget<Text>(line).style!.fontSize!),
      );
      nameTops.add(tester.getTopLeft(find.text(level.title(l10n))).dy);
    }
    expect(nameTops, hasLength(1));
  });

  // The level tiles take the play buttons' fixed rectangle, so they cannot
  // grow with the text.
  testWidgets('a very large system text size does not overflow a level tile', (
    tester,
  ) async {
    // Wide enough that the test font's level names stay on one row at this
    // size, so what is measured is the name plus its line.
    tester.view.physicalSize = const Size(700, 140);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2.2)),
          child: child!,
        ),
        home: Scaffold(
          body: SizedBox(
            height: 84,
            child: PlayLevelChoices(levels: PlayLevel.values, onChosen: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
