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
    tester.view.physicalSize = const Size(320, 140);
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
    for (final level in PlayLevel.values) {
      expect(
        find.descendant(
          of: find.widgetWithText(ElevatedButton, level.title(l10n)),
          matching: find.text(level.tileLine(l10n)),
        ),
        findsOneWidget,
      );
    }
  });
}
