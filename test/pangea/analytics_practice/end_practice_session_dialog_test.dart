import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/end_practice_session_dialog.dart';

void main() {
  testWidgets('shows its whole message over a short practice panel', (
    tester,
  ) async {
    // A phone on its side, where the panel is about 200 tall.
    tester.view.physicalSize = const Size(667, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late BuildContext panelContext;
    bool? ended;
    await tester.pumpWidget(
      MaterialApp(
        // The test font is twice as wide as the app's.
        theme: ThemeData(
          textTheme: const TextTheme(
            bodyMedium: TextStyle(fontSize: 7, height: 20 / 7),
            headlineSmall: TextStyle(fontSize: 12, height: 32 / 12),
          ),
        ),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 200,
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (context) {
                  panelContext = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    EndPracticeSessionDialog.confirmAndEnd(
      panelContext,
      type: ConstructTypeEnum.vocab,
    ).then((value) => ended = value);
    await tester.pumpAndSettle();

    final l10n = L10n.of(panelContext);
    expect(
      find.text(l10n.exitVocabPracticeSession, findRichText: true),
      findsWidgets,
    );
    // The message scrolls inside its own box when the dialog is too short.
    final box = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(Scrollable),
      ),
    );
    expect(box.position.maxScrollExtent, 0);

    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(ended, isFalse);
  });
}
