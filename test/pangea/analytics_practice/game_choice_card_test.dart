import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A card rebuilt after the practice panel closed must come back showing the
/// choice the learner already picked — the selection is session state, not
/// card state (#8309).
void main() {
  Future<void> pumpCard(
    WidgetTester tester, {
    required bool isSelected,
    bool shouldFlip = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: GameChoiceCard(
          targetId: 'target',
          onPressed: () {},
          isCorrect: false,
          isSelected: isSelected,
          shouldFlip: shouldFlip,
          altChild: const Text('revealed'),
          child: const Text('choice'),
        ),
      ),
    ),
  );

  ThemeData themeOf(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(GameChoiceCard)));

  Color wrongFill(WidgetTester tester) =>
      GameChoiceCard.answerFill(themeOf(tester), isCorrect: false);

  Color? fillOf(WidgetTester tester) {
    final container = tester.widget<Container>(
      find.descendant(
        of: find.byType(GameChoiceCard),
        matching: find.byType(Container),
      ),
    );
    // Nothing is painted over the card's text.
    final foreground = container.foregroundDecoration as BoxDecoration?;
    expect(foreground?.color, isNull);
    expect(foreground?.border, isNull);
    return (container.decoration as BoxDecoration?)?.color;
  }

  group('GameChoiceCard', () {
    testWidgets('an unselected choice is untinted', (tester) async {
      await pumpCard(tester, isSelected: false);
      expect(fillOf(tester), GameChoiceCard.neutralFill(themeOf(tester)));
    });

    testWidgets('a choice selected earlier in the session is tinted on first '
        'build', (tester) async {
      await pumpCard(tester, isSelected: true);
      expect(fillOf(tester), wrongFill(tester));
    });

    testWidgets('a flip card selected earlier rebuilds already revealed', (
      tester,
    ) async {
      await pumpCard(tester, isSelected: true, shouldFlip: true);
      expect(find.text('revealed'), findsOneWidget);
      expect(find.text('choice'), findsNothing);
    });

    // The XP burst finds its anchor through the registry's key; with only
    // the link registered, an answer shows no burst.
    testWidgets('registers the anchor the XP burst rises from', (tester) async {
      await pumpCard(tester, isSelected: false);
      expect(
        MatrixState.pAnyState.layerLinkAndKey('target').key.currentContext,
        isNotNull,
      );
    });

    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      testWidgets('is reached by Tab and picked by ${key.keyLabel}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpCard(tester, isSelected: false);
        final size = tester.getSize(find.text('choice'));
        final content = tester.element(find.text('choice'));
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        Container card() => tester.widget<Container>(
          find.descendant(
            of: find.byType(GameChoiceCard),
            matching: find.byType(Container),
          ),
        );
        final ring = card().foregroundDecoration as BoxDecoration?;
        expect(ring?.border, isNotNull);
        expect(ring?.color, isNull);
        expect(tester.getSize(find.text('choice')), size);
        // The same element: content with its own loading does not start over.
        expect(tester.element(find.text('choice')), same(content));

        await tester.sendKeyEvent(key);
        await tester.pump();
        expect((card().decoration as BoxDecoration?)?.color, wrongFill(tester));
        expect(
          tester.getSemantics(find.text('choice')),
          isSemantics(isButton: true, isSelected: true, hasTapAction: true),
        );
        semantics.dispose();
      });
    }

    testWidgets('tapping tints the card', (tester) async {
      await pumpCard(tester, isSelected: false);
      await tester.tap(find.byType(GameChoiceCard));
      await tester.pump();
      expect(fillOf(tester), wrongFill(tester));
    });
  });
}
