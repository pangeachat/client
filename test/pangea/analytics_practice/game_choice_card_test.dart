import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_hint_button_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_hint_section_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/emoji_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/meaning_choice_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../contrast_ratio.dart';
import '../sync_l10n.dart';

/// A card rebuilt after the practice panel closed must come back showing the
/// choice the learner already picked — the selection is session state, not
/// card state (#8309).
void main() {
  late List<LocalizationsDelegate<dynamic>> l10n;
  setUpAll(() async => l10n = await SyncL10n.delegates());

  Future<void> pumpCard(
    WidgetTester tester, {
    required bool isSelected,
    bool shouldFlip = false,
    bool isCorrect = false,
    bool shrinkWrap = false,
    Brightness brightness = Brightness.light,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: l10n,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: GameChoiceCard(
          targetId: 'target',
          onPressed: () {},
          isCorrect: isCorrect,
          shrinkWrap: shrinkWrap,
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

    for (final (isCorrect, name, icon) in [
      (true, 'Correct', Icons.check_circle),
      (false, 'Incorrect', Icons.cancel),
    ]) {
      for (final shouldFlip in [false, true]) {
        testWidgets('a picked ${shouldFlip ? 'flip ' : ''}card says and shows '
            'it is $name, and only once picked', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpCard(
            tester,
            isSelected: false,
            isCorrect: isCorrect,
            shouldFlip: shouldFlip,
          );
          expect(
            tester.getSemantics(find.text('choice')),
            isSemantics(label: 'choice', value: ''),
          );
          expect(find.byIcon(icon), findsNothing);

          await tester.tap(find.byType(GameChoiceCard));
          await tester.pumpAndSettle();
          final shown = shouldFlip ? 'revealed' : 'choice';
          expect(
            tester.getSemantics(find.text(shown)),
            isSemantics(label: shown, value: name),
          );
          expect(find.byIcon(icon), findsOneWidget);
          semantics.dispose();
        });
      }

      for (final brightness in Brightness.values) {
        testWidgets('the $name mark clears 3:1 on its card, '
            '${brightness.name}', (tester) async {
          await pumpCard(
            tester,
            isSelected: true,
            isCorrect: isCorrect,
            brightness: brightness,
          );
          expect(
            contrastRatio(
              tester.widget<Icon>(find.byIcon(icon)).color!,
              fillOf(tester)!,
            ),
            greaterThanOrEqualTo(3.0),
          );
        });
      }
    }

    testWidgets('a picked emoji is neither right nor wrong', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: l10n,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: EmojiChoiceCard(
              emoji: '🐈',
              targetId: 'emoji',
              onPressed: () {},
              height: 80.0,
              isSelected: true,
            ),
          ),
        ),
      );
      expect(
        tester.getSemantics(find.text('🐈')),
        isSemantics(label: '🐈', value: '', isSelected: true),
      );
      expect(find.byIcon(Icons.check_circle), findsNothing);
      semantics.dispose();
    });

    testWidgets('the mark on a chip sits clear of its edge and its text', (
      tester,
    ) async {
      await pumpCard(tester, isSelected: true, shrinkWrap: true);
      final card = tester.getRect(
        find
            .descendant(
              of: find.byType(GameChoiceCard),
              matching: find.byType(Container),
            )
            .first,
      );
      final mark = tester.getRect(find.byIcon(Icons.cancel));
      expect(card.right - mark.right, 4.0);
      expect(mark.top - card.top, 4.0);
      expect(mark.left, greaterThanOrEqualTo(card.right - 16.0));
    });

    testWidgets('the mark mirrors the emoji at the other end of the card', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: l10n,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: MeaningChoiceCard(
              choiceId: ConstructIdentifier(
                lemma: 'aceptar',
                type: ConstructTypeEnum.vocab,
                category: 'verb',
              ).string,
              targetId: 'mirror',
              displayText: 'accept',
              emoji: '✅',
              onPressed: () {},
              isCorrect: false,
              height: 60.0,
              isSelected: true,
            ),
          ),
        ),
      );
      final card = tester.getRect(find.byType(GameChoiceCard));
      final emoji = tester.getRect(find.text('✅'));
      final mark = tester.getRect(find.byIcon(Icons.cancel));
      expect(
        card.right - mark.center.dx,
        moreOrLessEquals(emoji.center.dx - card.left, epsilon: 0.5),
      );
      expect(mark.center.dy, moreOrLessEquals(card.center.dy, epsilon: 0.5));
      // The circle is 20 of the icon's 24, and an emoji 1.15 of its font size.
      expect(mark.width * 20 / 24, moreOrLessEquals(19.2 * 1.15, epsilon: 0.1));
      expect(
        tester.getRect(find.text('aceptar')).right,
        lessThanOrEqualTo(mark.left + mark.width * 2 / 24),
      );
    });

    testWidgets('the hint button is named, says whether the hint is showing, '
        'and is disabled only when a press does nothing', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final (enabled, showing) in [
        (true, false),
        // A second press hides the translation, so it still acts.
        (true, true),
        (false, true),
        (false, false),
      ]) {
        var presses = 0;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: l10n,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: AnalyticsPracticeExerciseHintSection(
                key: ValueKey((enabled, showing)),
                analyticsPracticeExercise: GrammarErrorPracticeExerciseModel(
                  tokens: const [],
                  langCode: 'es',
                  multipleChoiceContent: MultipleChoicePracticeExercise(
                    choices: {'come', 'comes'},
                    answers: {'come'},
                  ),
                  text: 'El gato comes',
                  errorOffset: 8,
                  errorLength: 5,
                  eventID: r'$evt',
                  translation: 'The cat eats',
                ),
                onPressed: () => presses++,
                enabled: enabled,
                hintPressed: showing,
              ),
            ),
          ),
        );
        expect(
          tester.getSemantics(find.byType(HintButton)),
          isSemantics(
            label: 'Hint',
            isButton: true,
            isEnabled: enabled,
            isExpanded: showing,
          ),
        );
        await tester.tap(find.byType(HintButton));
        await tester.pumpAndSettle();
        expect(presses, enabled ? 1 : 0);
      }
      semantics.dispose();
    });
  });
}
