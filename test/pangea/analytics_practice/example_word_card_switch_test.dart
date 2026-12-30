import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_builder.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import '../word_card_test_matrix.dart';

PangeaToken _token(String text, int offset) => PangeaToken(
  text: PangeaTokenText(content: text, offset: offset, length: text.length),
  lemma: Lemma(text: text, saveVocab: true, form: text),
  pos: 'NOUN',
  morph: const {},
);

/// With a word card open on a practice example, a tap on another word opens
/// that word's card in one tap, as activity vocab does (#9122), instead of
/// the first tap only dismissing the open card.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final info = ExampleMessageInfo(
    exampleMessage: const [TextSpan(text: 'perro gato come')],
    tokens: [_token('perro', 0), _token('gato', 6), _token('come', 11)],
    targetOffset: 6,
  );
  String cardFor(int offset) =>
      'practice-example-word-${identityHashCode(info)}-$offset';
  bool cardIsOpen(int offset) =>
      MatrixState.pAnyState.isOverlayOpen(overlayKey: cardFor(offset));

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('example_words');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // The word plays on open; the engine is not under test here. The `get*`
    // queries must answer with a list (see activity_vocab_card_toggle_test).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          methodCall,
        ) async {
          return methodCall.method.startsWith('get') ? [] : 1;
        });
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    MatrixState.pAnyState.closeAllOverlays(force: true);
    await client.dispose();
  });

  Future<void> tapWord(WidgetTester tester, String word) async {
    // The page word, not the open card's lemma: the first match is the page.
    await tester.tapAt(
      tester.getCenter(find.text(word, findRichText: true).first),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('one tap moves the card from one word to another', (
    tester,
  ) async {
    await tester.pumpWidget(
      WordCardTestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ExampleMessageWords(
                info: info,
                langCode: 'es',
                wordHelp: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapWord(tester, 'perro');
    expect(cardIsOpen(0), isTrue, reason: 'a tap opens the card');

    await tapWord(tester, 'come');
    expect(cardIsOpen(0), isFalse, reason: 'the tap closed this card');
    expect(cardIsOpen(11), isTrue, reason: "and opened the other word's card");

    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump();
    expect(cardIsOpen(11), isFalse, reason: 'a tap away still dismisses');

    // Let the card repos' storage timer fire before the test ends.
    await tester.pump(const Duration(seconds: 1));
  });

  Future<void> pumpWords(
    WidgetTester tester,
    ExampleMessageInfo words, {
    bool concealTarget = false,
  }) async {
    await tester.pumpWidget(
      WordCardTestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ExampleMessageWords(
                info: words,
                langCode: 'es',
                wordHelp: true,
                concealTarget: concealTarget,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a second copy of the practised word keeps the answer hidden', (
    tester,
  ) async {
    final twice = ExampleMessageInfo(
      exampleMessage: const [TextSpan(text: 'gato come gato')],
      tokens: [_token('gato', 0), _token('come', 5), _token('gato', 10)],
      targetOffset: 0,
    );
    await pumpWords(tester, twice, concealTarget: true);

    await tester.tapAt(
      tester.getCenter(find.text('gato', findRichText: true).last),
    );
    await tester.pump();
    await tester.pump();
    final card = tester.widget<WordZoomWidget>(find.byType(WordZoomWidget));
    expect(card.concealAnswer, isTrue);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a word opens its card from the keyboard', (tester) async {
    await pumpWords(tester, info);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(cardIsOpen(0), isTrue, reason: 'Tab reaches the first word');

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an offline card fetches no pronunciation', (tester) async {
    late PhoneticTranscriptionBuilderState loader;
    await tester.pumpWidget(
      MaterialApp(
        home: PhoneticTranscriptionBuilder(
          textLanguage: LanguageModel.unknown,
          text: 'gato',
          enabled: false,
          builder: (context, state) {
            loader = state;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pump();
    expect(loader.state, isA<AsyncIdle<PTResponse>>());
  });
}
