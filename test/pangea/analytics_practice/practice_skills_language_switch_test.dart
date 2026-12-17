import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' show Client, LoginState;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The device keeps the exercise types a learner turned off until they log
/// out (practice-exercises.instructions.md, "Start page"). A language change
/// erased them, so Speaking came back on. These run the real controller's
/// language and logout handling over the real store.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const vocabChoice = {LearningSkillsEnum.reading, LearningSkillsEnum.hearing};
  const grammarChoice = {PracticeExerciseTypeEnum.grammarError};
  // Any box a language change does erase, to tell when the clearing has run.
  const erasedBox = 'lemma_storage';

  late Client client;
  late PangeaController controller;

  LanguageModel lang(String code) =>
      LanguageModel(langCode: code, displayName: code);

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeserver.notexisting'},
    );
    // A saved language list, so the controller fetches none.
    SharedPreferences.setMockInitialValues({
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: LanguageConstants.languageList,
      }),
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
    });
    final tempDir = await Directory.systemTemp.createTemp('practice_skills');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    await GetStorage.init(erasedBox);
    client = await getTestClient();
  });

  tearDownAll(() => client.dispose());

  Future<void> makeChoice() async {
    controller = PangeaController(
      matrixState: FakePangeaController(client: client).matrixState,
    );
    MatrixState.pangeaController = controller;
    await PracticeSkillsStore.save(vocabChoice);
    await PracticeSkillsStore.saveGrammar(grammarChoice);
    await GetStorage(erasedBox).write('marker', true);
  }

  Future<void> untilCleared() async {
    for (var i = 0; i < 100; i++) {
      if (GetStorage(erasedBox).read('marker') == null) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(GetStorage(erasedBox).read('marker'), isNull);
    // The boxes are erased together; let the last of them finish.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  final switches = {
    'target': LanguageUpdate(
      prevBaseLang: lang('en'),
      baseLang: lang('en'),
      prevTargetLang: lang('es'),
      targetLang: lang('fr'),
    ),
    'base': LanguageUpdate(
      prevBaseLang: lang('en'),
      baseLang: lang('de'),
      prevTargetLang: lang('es'),
      targetLang: lang('es'),
    ),
  };

  for (final MapEntry(key: name, value: update) in switches.entries) {
    testWidgets('the start page still shows the choice after a $name-language '
        'switch', (tester) async {
      late Set<LearningSkillsEnum> skills;
      await tester.runAsync(() async {
        await makeChoice();
        controller.userController.languageStream.add(update);
        await untilCleared();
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
    late BuildContext context;
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => LocaleProvider(),
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await makeChoice();
      await controller.handleLoginStateChange(
        LoginState.loggedOut,
        null,
        context,
      );
      await untilCleared();
      expect(await PracticeSkillsStore.load(), PracticeSkillsStore.vocabSkills);
      expect(
        await PracticeSkillsStore.loadGrammar(),
        PracticeSkillsStore.grammarTypes,
      );
    });
  });
}
