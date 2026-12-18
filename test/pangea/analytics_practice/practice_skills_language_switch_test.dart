import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import '../storage_clearing_harness.dart';

/// The device keeps the exercise types a learner turned off until they log
/// out (practice-exercises.instructions.md, "Start page"). A language change
/// erased them, so Speaking came back on. These run the real controller's
/// language and logout handling over the real store.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const vocabChoice = {LearningSkillsEnum.reading, LearningSkillsEnum.hearing};
  const grammarChoice = {PracticeExerciseTypeEnum.grammarError};

  final harness = StorageClearingHarness();
  setUpAll(harness.setUpAll);
  tearDownAll(harness.tearDownAll);

  Future<void> makeChoice() async {
    await harness.start();
    await PracticeSkillsStore.save(vocabChoice);
    await PracticeSkillsStore.saveGrammar(grammarChoice);
  }

  for (final MapEntry(key: name, value: update) in languageSwitches.entries) {
    testWidgets('the start page still shows the choice after a $name-language '
        'switch', (tester) async {
      late Set<LearningSkillsEnum> skills;
      await tester.runAsync(() async {
        await makeChoice();
        await harness.switchLanguage(update);
        skills = await PracticeSkillsStore.load();
        expect(await PracticeSkillsStore.loadGrammar(), grammarChoice);
      });

      // The next session, dealt from the stored choice as the panel does.
      final session = AnalyticsPracticeSessionModel.vocab(
        words: [
          for (final lemma in ['a', 'b', 'c'])
            PracticeWord(
              token: PangeaToken(
                text: PangeaTokenText(content: lemma, offset: 0, length: 1),
                lemma: Lemma(text: lemma, saveVocab: true, form: lemma),
                pos: 'NOUN',
                morph: const {},
              ),
              skills: PracticeSkillsStore.vocabSkills,
            ),
        ],
        skills: skills,
        userL1: update.baseLang.langCode,
        userL2: update.targetLang.langCode,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: PracticeStartPage(
              type: ConstructTypeEnum.vocab,
              count: session.plannedPoints.length,
              emojiWords: const [],
              offline: false,
              skills: session.skills,
              availableSkills: session.availableSkills,
              onSkillsChanged: (_) {},
              onStart: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      bool selected(String label) => tester
          .widget<PracticeSkillTile>(
            find.widgetWithText(PracticeSkillTile, label),
          )
          .selected;
      expect(selected('Meaning'), isTrue);
      expect(selected('Listening'), isTrue);
      expect(selected('Speaking'), isFalse);
    });
  }

  testWidgets('logging out erases the choice', (tester) async {
    final context = await harness.pumpLogoutContext(tester);
    await tester.runAsync(() async {
      await makeChoice();
      await harness.logOut(context);
      expect(await PracticeSkillsStore.load(), PracticeSkillsStore.vocabSkills);
      expect(
        await PracticeSkillsStore.loadGrammar(),
        PracticeSkillsStore.grammarTypes,
      );
    });
  });
}
