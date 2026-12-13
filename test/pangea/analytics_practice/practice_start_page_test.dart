import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';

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
            offline: false,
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

  testWidgets('grammar shows its count and no chips', (tester) async {
    await pump(tester, type: ConstructTypeEnum.morph);

    expect(find.text('grammar points to practice'), findsOneWidget);
    expect(find.byType(PracticeSkillTile), findsNothing);
    expect(find.text('Start'), findsOneWidget);
  });
}
