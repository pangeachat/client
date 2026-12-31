import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_complete_card.dart';

/// The card a finished course shows: its Practice button is the Can-Do card's
/// light purple one, and fits a narrow phone with large text.
void main() {
  for (final (width, textScale) in [(390.0, 1.0), (320.0, 2.0)]) {
    testWidgets(
      'Practice is the tonal button ($width wide, text x$textScale)',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 900),
                textScaler: TextScaler.linear(textScale),
              ),
              child: const Scaffold(
                body: SingleChildScrollView(
                  child: CourseCompleteCard(objectiveCount: 12),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final button = find.widgetWithText(BoldTonalButton, 'Practice');
        expect(button, findsOneWidget);
        expect(tester.widget<BoldTonalButton>(button).onPressed, isNotNull);
        // It hugs its label rather than filling the padded card.
        expect(tester.getSize(button).width, lessThan(width - 32));
      },
    );
  }
}
