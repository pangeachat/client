import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The start page every fresh practice session opens on
/// (practice-exercises.instructions.md, "Start page").
void main() {
  late List<Set<PracticeExerciseTypeEnum>> changes;
  late int starts;
  late List<int> sizes;
  late List<int> chosen;

  setUp(() {
    changes = [];
    starts = 0;
    sizes = [];
    chosen = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    ConstructTypeEnum type = ConstructTypeEnum.vocab,
    Set<PracticeExerciseTypeEnum> vocabTypes = PracticeSkillsStore.vocabTypes,
    Set<PracticeExerciseTypeEnum> available = PracticeSkillsStore.vocabTypes,
    int maxSize = 20,
    bool scoped = false,
    bool offline = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PracticeStartPage(
            type: type,
            count: 8,
            size: 8,
            maxSize: maxSize,
            maxXp: 56,
            secondsForBonus: 138,
            onSizeChanged: sizes.add,
            onSizeChosen: chosen.add,
            emojiWords: const [],
            offline: offline,
            scoped: scoped,
            vocabTypes: vocabTypes,
            availableVocabTypes: available,
            onVocabTypesChanged: changes.add,
            onStart: () => starts++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder chip(String label) => find.widgetWithText(PracticeSkillTile, label);

  testWidgets('vocab shows the count, chips and Start', (tester) async {
    await pump(tester);

    expect(find.text('8'), findsOneWidget);
    expect(find.text('words to practice'), findsOneWidget);
    for (final label in ['Meaning', 'Emoji choice', 'Listening', 'Speaking']) {
      expect(tester.widget<PracticeSkillTile>(chip(label)).selected, isTrue);
    }

    await tester.tap(find.text('Start'));
    expect(starts, 1);
  });

  // Will, 2026-12-30.
  testWidgets('the slider moves in tens, then to all there are, over the time '
      'and XP goals', (tester) async {
    await pump(tester, maxSize: 23);
    expect(find.text('02:18'), findsOneWidget);
    expect(find.text('56 XP'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.divisions, 2);
    expect(
      [
        for (final step in [1.0, 2.0, 3.0])
          slider.semanticFormatterCallback!(step),
      ],
      ['10', '20', '23'],
    );

    await tester.tap(find.byType(Slider));
    expect(sizes.last, 20);
    await tester.drag(find.byType(Slider), const Offset(2000, 0));
    expect(sizes.last, 30);
    expect(chosen, [20, 30]);
  });

  testWidgets('the slider is dimmed with no more than one step of words', (
    tester,
  ) async {
    for (final maxSize in [4, 10]) {
      await pump(tester, maxSize: maxSize);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    }
  });

  testWidgets('Start spans the page at its foot', (tester) async {
    await pump(tester);
    final page = tester.getRect(find.byType(PracticeStartPage));
    final start = tester.getRect(find.bySubtype<FilledButton>());
    expect(start.width, page.width - 32.0);
    expect(page.bottom - start.bottom, 16.0);
  });

  testWidgets('turning a chip off asks for the remaining types', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(chip('Speaking'));
    expect(changes, [
      {
        PracticeExerciseTypeEnum.lemmaMeaning,
        PracticeExerciseTypeEnum.lemmaEmoji,
        PracticeExerciseTypeEnum.lemmaAudio,
      },
    ]);
  });

  testWidgets('a phone shows the tiles two to a line, names in full', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pump(tester);

    final meaning = tester.getRect(chip('Meaning'));
    final emoji = tester.getRect(chip('Emoji choice'));
    final listening = tester.getRect(chip('Listening'));
    expect(emoji.top, meaning.top);
    expect(listening.top, greaterThan(meaning.bottom));
    expect(listening.width, meaning.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a screen reader can toggle a tile', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);

    tester.semantics.tap(find.semantics.byLabel('Speaking'));
    await tester.pump();
    expect(changes, [
      {
        PracticeExerciseTypeEnum.lemmaMeaning,
        PracticeExerciseTypeEnum.lemmaEmoji,
        PracticeExerciseTypeEnum.lemmaAudio,
      },
    ]);
    handle.dispose();
  });

  // A browser focuses only what is focusable to it. Tabbing to a tile that was
  // not left its focus on the slider, which lost it by dimming.
  testWidgets('the keyboard focuses a tile, as the browser sees it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester);

    final tile = find.semantics.byLabel('Meaning');
    expect(
      tile,
      isSemantics(
        label: 'Meaning',
        hasCheckedState: true,
        isChecked: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        isFocused: false,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    tester.semantics.performAction(tile, SemanticsAction.focus);
    await tester.pumpAndSettle();
    expect(tile, isSemantics(isFocused: true));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(
      changes.single,
      isNot(contains(PracticeExerciseTypeEnum.lemmaMeaning)),
    );
    handle.dispose();
  });

  testWidgets('the last chip on stays on', (tester) async {
    await pump(tester, vocabTypes: {PracticeExerciseTypeEnum.lemmaAudio});

    await tester.tap(chip('Listening'));
    expect(changes, isEmpty);

    await tester.tap(chip('Speaking'));
    expect(changes, [
      {PracticeExerciseTypeEnum.lemmaAudio, PracticeExerciseTypeEnum.readAloud},
    ]);
  });

  testWidgets('a type with no words is disabled', (tester) async {
    await pump(
      tester,
      vocabTypes: {PracticeExerciseTypeEnum.lemmaMeaning},
      available: {PracticeExerciseTypeEnum.lemmaMeaning},
    );

    expect(
      tester.widget<PracticeSkillTile>(chip('Speaking')).onChanged,
      isNull,
    );
    expect(
      tester.widget<PracticeSkillTile>(chip('Listening')).onChanged,
      isNull,
    );
    expect(
      tester.widget<PracticeSkillTile>(chip('Meaning')).onChanged,
      isNotNull,
    );
  });

  group("a goal's or an activity's practice says why a type is off:", () {
    const pausedToday =
        'You practiced these words this way today. Try again tomorrow.';
    const meaningOnly = 'This practice covers meanings only.';
    const offlineReason = 'Needs an internet connection.';
    const allChosen = "You've already picked emojis for these words";

    Future<void> expectReason(
      WidgetTester tester,
      Set<PracticeExerciseTypeEnum> available,
      String reason, {
      String tile = 'Listening',
      bool offline = false,
    }) async {
      await pump(
        tester,
        vocabTypes: available,
        available: available,
        scoped: true,
        offline: offline,
      );
      await tester.tap(chip(tile));
      await tester.pumpAndSettle();
      for (final text in [pausedToday, meaningOnly, offlineReason, allChosen]) {
        expect(find.text(text), text == reason ? findsOneWidget : findsNothing);
      }
      expect(changes, isEmpty);
    }

    testWidgets('its words were heard today', (tester) async {
      await expectReason(tester, {
        PracticeExerciseTypeEnum.lemmaMeaning,
        PracticeExerciseTypeEnum.readAloud,
      }, pausedToday);
    });

    testWidgets('its words were heard and read today', (tester) async {
      await expectReason(tester, {
        PracticeExerciseTypeEnum.readAloud,
      }, pausedToday);
    });

    testWidgets('the learner has used none of its words', (tester) async {
      for (final tile in ['Listening', 'Emoji choice']) {
        await expectReason(
          tester,
          {PracticeExerciseTypeEnum.lemmaMeaning},
          meaningOnly,
          tile: tile,
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('its words all have an emoji', (tester) async {
      await expectReason(
        tester,
        {
          PracticeExerciseTypeEnum.lemmaMeaning,
          PracticeExerciseTypeEnum.readAloud,
        },
        allChosen,
        tile: 'Emoji choice',
      );
    });

    testWidgets('it runs offline', (tester) async {
      await expectReason(
        tester,
        {PracticeExerciseTypeEnum.lemmaMeaning},
        offlineReason,
        offline: true,
      );
    });
  });

  testWidgets('a dimmed type says why on a tap', (tester) async {
    await pump(
      tester,
      vocabTypes: {PracticeExerciseTypeEnum.lemmaAudio},
      available: {PracticeExerciseTypeEnum.lemmaAudio},
    );

    await tester.tap(chip('Meaning'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text(
        'You practiced these words this way today. Try again tomorrow.',
      ),
      findsOneWidget,
    );
    expect(changes, isEmpty);
  });

  group('grammar', () {
    late List<Set<PracticeExerciseTypeEnum>> grammarChanges;

    Future<void> pumpGrammar(
      WidgetTester tester, {
      Set<PracticeExerciseTypeEnum> types = PracticeSkillsStore.grammarTypes,
      Set<PracticeExerciseTypeEnum> available =
          PracticeSkillsStore.grammarTypes,
      bool offline = false,
    }) async {
      grammarChanges = [];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: PracticeStartPage(
              type: ConstructTypeEnum.morph,
              count: 8,
              size: 8,
              maxSize: 20,
              maxXp: 56,
              secondsForBonus: 138,
              onSizeChanged: (_) {},
              onSizeChosen: (_) {},
              emojiWords: const [],
              offline: offline,
              vocabTypes: const {},
              availableVocabTypes: const {},
              onVocabTypesChanged: changes.add,
              grammarTypes: types,
              availableGrammarTypes: available,
              onGrammarTypesChanged: grammarChanges.add,
              onStart: () => starts++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows its count and its two tiles, both on', (tester) async {
      await pumpGrammar(tester);

      expect(find.text('grammar points to practice'), findsOneWidget);
      for (final label in ['Grammar name', 'Correction review']) {
        expect(tester.widget<PracticeSkillTile>(chip(label)).selected, isTrue);
      }
      expect(chip('Meaning'), findsNothing);
      expect(find.text('Start'), findsOneWidget);
    });

    testWidgets('turning a tile off asks for the other', (tester) async {
      await pumpGrammar(tester);

      await tester.tap(chip('Grammar name'));
      expect(grammarChanges, [
        {PracticeExerciseTypeEnum.grammarError},
      ]);
    });

    testWidgets('the last tile on stays on', (tester) async {
      await pumpGrammar(tester, types: {PracticeExerciseTypeEnum.grammarError});

      await tester.tap(chip('Correction review'));
      expect(grammarChanges, isEmpty);
    });

    testWidgets('a type with nothing to practice is dimmed and says why', (
      tester,
    ) async {
      await pumpGrammar(
        tester,
        types: {PracticeExerciseTypeEnum.grammarCategory},
        available: {PracticeExerciseTypeEnum.grammarCategory},
      );

      expect(
        tester.widget<PracticeSkillTile>(chip('Correction review')).onChanged,
        isNull,
      );
      await tester.tap(chip('Correction review'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text(
          'Nothing to practice this way right now. Keep chatting, or try '
          'again tomorrow.',
        ),
        findsOneWidget,
      );
      expect(grammarChanges, isEmpty);
    });

    testWidgets('offline, grammar names without saved labels need a '
        'connection', (tester) async {
      await pumpGrammar(
        tester,
        types: {PracticeExerciseTypeEnum.grammarError},
        available: {PracticeExerciseTypeEnum.grammarError},
        offline: true,
      );

      await tester.tap(chip('Grammar name'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Needs an internet connection.'), findsOneWidget);
    });
  });
}
