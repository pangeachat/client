import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The start page every fresh practice session opens on
/// (practice-exercises.instructions.md, "Start page").
void main() {
  late List<Set<LearningSkillsEnum>> changes;
  late int starts;

  setUp(() {
    changes = [];
    starts = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    ConstructTypeEnum type = ConstructTypeEnum.vocab,
    Set<LearningSkillsEnum> skills = PracticeSkillsStore.vocabSkills,
    Set<LearningSkillsEnum> available = PracticeSkillsStore.vocabSkills,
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
            emojiWords: const [],
            offline: offline,
            scoped: scoped,
            skills: skills,
            availableSkills: available,
            onSkillsChanged: changes.add,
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
    for (final label in ['Meaning', 'Listening', 'Speaking']) {
      expect(tester.widget<PracticeSkillTile>(chip(label)).selected, isTrue);
    }

    await tester.tap(find.text('Start'));
    expect(starts, 1);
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
      {LearningSkillsEnum.reading, LearningSkillsEnum.hearing},
    ]);
  });

  testWidgets('a screen reader can toggle a tile', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);

    tester.semantics.tap(find.semantics.byLabel('Speaking'));
    await tester.pump();
    expect(changes, [
      {LearningSkillsEnum.reading, LearningSkillsEnum.hearing},
    ]);
    handle.dispose();
  });

  testWidgets('the last chip on stays on', (tester) async {
    await pump(tester, skills: {LearningSkillsEnum.hearing});

    await tester.tap(chip('Listening'));
    expect(changes, isEmpty);

    await tester.tap(chip('Speaking'));
    expect(changes, [
      {LearningSkillsEnum.hearing, LearningSkillsEnum.speaking},
    ]);
  });

  testWidgets('a type with no words is disabled', (tester) async {
    await pump(
      tester,
      skills: {LearningSkillsEnum.reading},
      available: {LearningSkillsEnum.reading},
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

  group("a goal's or an activity's practice says why Listening is off:", () {
    const pausedToday =
        'You practiced these words this way today. Try again tomorrow.';
    const meaningOnly = 'This practice covers meanings only.';
    const offlineReason = 'Needs an internet connection.';

    Future<void> expectReason(
      WidgetTester tester,
      Set<LearningSkillsEnum> available,
      String reason, {
      bool offline = false,
    }) async {
      await pump(
        tester,
        skills: available,
        available: available,
        scoped: true,
        offline: offline,
      );
      await tester.tap(chip('Listening'));
      await tester.pumpAndSettle();
      for (final text in [pausedToday, meaningOnly, offlineReason]) {
        expect(find.text(text), text == reason ? findsOneWidget : findsNothing);
      }
      expect(changes, isEmpty);
    }

    testWidgets('its words were heard today', (tester) async {
      await expectReason(tester, {
        LearningSkillsEnum.reading,
        LearningSkillsEnum.speaking,
      }, pausedToday);
    });

    testWidgets('its words were heard and read today', (tester) async {
      await expectReason(tester, {LearningSkillsEnum.speaking}, pausedToday);
    });

    testWidgets('the learner has used none of its words', (tester) async {
      await expectReason(tester, {LearningSkillsEnum.reading}, meaningOnly);
    });

    testWidgets('it runs offline', (tester) async {
      await expectReason(
        tester,
        {LearningSkillsEnum.reading},
        offlineReason,
        offline: true,
      );
    });
  });

  testWidgets('a dimmed type says why on a tap', (tester) async {
    await pump(
      tester,
      skills: {LearningSkillsEnum.hearing},
      available: {LearningSkillsEnum.hearing},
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
              emojiWords: const [],
              offline: offline,
              skills: const {},
              availableSkills: const {},
              onSkillsChanged: changes.add,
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
