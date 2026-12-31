import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart' hide Profile;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/instructions/instruction_settings.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_content_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_message_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_notifier.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/audio_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/ongoing_analytics_practice_session_view.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../contrast_ratio.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../word_card_test_matrix.dart';

/// The vocab listening exercise ("Select all the words you hear in the
/// audio"), pumped through the real session view: how readable the small
/// transcriptions are on every chip, and what the message and the tip look
/// like around the choices.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// WCAG 1.4.3, for text under 18pt.
  const minTextRatio = 4.5;

  late Client client;
  late SharedPreferences store;

  setUpAll(() async => store = await setUpListeningTests());
  setUp(() async => client = await getTestClient());
  tearDown(() async => client.dispose());

  Finder card(String word) => find.ancestor(
    of: find.text(word),
    matching: find.byType(AudioChoiceCard),
  );

  Color fillOf(WidgetTester tester, String word) {
    final container = tester.widget<Container>(
      find.descendant(of: card(word), matching: find.byType(Container)).first,
    );
    expect(
      (container.foregroundDecoration as BoxDecoration?)?.color,
      isNull,
      reason: 'a wash over the text would dim it',
    );
    return (container.decoration! as BoxDecoration).color!;
  }

  // The tip sits under the choices, so its spent X would send the next Tab
  // out of the exercise.
  testWidgets('closing the tip with the keyboard goes to the first choice', (
    tester,
  ) async {
    await pumpListening(tester, client: client, store: store);
    final close = find.byTooltip('Close hint');
    Focus.of(tester.element(find.byIcon(Icons.close_outlined))).requestFocus();
    await tester.pump();
    expect(close, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);

    expect(tester.getSize(find.byType(InstructionsInlineTooltip)).height, 0);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      focused.findAncestorWidgetOfExactType<GameChoiceCard>(),
      tester.widget(find.byType(GameChoiceCard).first),
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'transcriptions clear $minTextRatio:1 on every chip, ${brightness.name}',
      (tester) async {
        await pumpListening(
          tester,
          client: client,
          store: store,
          brightness: brightness,
        );
        await showTranscriptions(tester);
        await tester.tap(find.text('喝'));
        await tester.tap(find.text('咖啡'));
        await settle(tester);

        final theme = Theme.of(tester.element(card('水')));
        final expectedFills = {
          '水': GameChoiceCard.neutralFill(theme),
          '喝': GameChoiceCard.answerFill(theme, isCorrect: true),
          '咖啡': GameChoiceCard.answerFill(theme, isCorrect: false),
        };
        for (final MapEntry(key: word, value: expected)
            in expectedFills.entries) {
          final fill = fillOf(tester, word);
          expect(fill, expected, reason: word);
          expect(fill.a, 1.0, reason: '$word: contrast needs an opaque fill');

          final transcription = tester.widget<Text>(
            find.descendant(
              of: card(word),
              matching: find.text(listeningWords[word]!),
            ),
          );
          final style = transcription.style!;
          expect(style.fontStyle, isNot(FontStyle.italic));
          expect(style.fontWeight, FontWeight.w500);
          expect(style.color!.a, 1.0, reason: '$word: full-strength ink');
          expect(
            contrastRatio(style.color!, fill),
            greaterThanOrEqualTo(minTextRatio),
            reason: 'transcription on the $word chip in ${brightness.name}',
          );
        }
      },
    );

    testWidgets(
      'the Show transcriptions label clears $minTextRatio:1 before and after '
      'it is pressed, ${brightness.name}',
      (tester) async {
        await pumpListening(
          tester,
          client: client,
          store: store,
          brightness: brightness,
        );
        final label = find.text('Show transcriptions');

        void expectReadable(String state) {
          final color = DefaultTextStyle.of(tester.element(label)).style.color!;
          expect(color.a, 1.0, reason: state);
          expect(
            contrastRatio(
              color,
              Theme.of(tester.element(label)).colorScheme.surface,
            ),
            greaterThanOrEqualTo(minTextRatio),
            reason: '$state in ${brightness.name}',
          );
        }

        expectReadable('before');
        await showTranscriptions(tester);
        expect(find.text('shuǐ'), findsOneWidget);
        expectReadable('pressed');
      },
    );
  }

  testWidgets('the tip sits below the choices and the transcriptions control', (
    tester,
  ) async {
    await pumpListening(tester, client: client, store: store);

    final choices = tester.getRect(card('水'));
    final control = tester.getRect(find.text('Show transcriptions'));
    final tip = tester.getRect(find.byType(InstructionsInlineTooltip));
    expect(tip.height, greaterThan(0));
    expect(choices.bottom, lessThan(control.top));
    expect(control.bottom, lessThan(tip.top));
  });

  for (final (who, senderId) in [
    ('someone else', '@mei:fakeServer.notExisting'),
    ('the learner', _learnerId),
  ]) {
    testWidgets('a message from $who has their avatar beside it', (
      tester,
    ) async {
      await pumpListening(
        tester,
        client: client,
        store: store,
        senderId: senderId,
      );

      final avatar = _seen(find.byType(Avatar));
      expect(tester.widget<Avatar>(avatar).userId, senderId);
      final avatarRect = tester.getRect(avatar);
      final player = tester.getRect(find.byType(AudioPlayerWidget));
      expect(avatarRect.overlaps(player), isFalse);
      // Their message is on the left, the learner's own on the right.
      senderId == client.userID
          ? expect(avatarRect.left, greaterThan(player.right))
          : expect(avatarRect.right, lessThan(player.left));
    });
  }

  testWidgets('the play button is named', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpListening(tester, client: client, store: store);
    // The clip is playing.
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("the last word's message leaves with it, and one word's stays "
      'through a rebuild', (tester) async {
    final first = otherExercises['meaning']!;
    final next = VocabMeaningPracticeExerciseModel(
      tokens: [_tokens[3]],
      langCode: 'zh',
      multipleChoiceContent: first.multipleChoiceContent,
    );
    Future<void> show(
      MultipleChoicePracticeExerciseModel exercise,
      Future<ExampleMessageInfo?> message,
    ) => pumpListening(
      tester,
      client: client,
      store: store,
      child: AnalyticsPracticeExerciseContent(
        analyticsPracticeExercise: exercise,
        showHint: false,
        exampleMessage: message,
        playbackSpeedController: AudioPlaybackSpeedController(),
        isComplete: false,
      ),
    );
    final message = find.byType(ExampleMessageWords);
    await show(first, Future.value(_message(_learnerId)));
    expect(message, findsOneWidget);
    // Each rebuild asks for the message again.
    await show(first, Completer<ExampleMessageInfo?>().future);
    expect(message, findsOneWidget);

    await show(next, Completer<ExampleMessageInfo?>().future);
    expect(message, findsNothing);
    expect(
      tester.getSize(find.byKey(exampleMessageSlotKey)).height,
      greaterThanOrEqualTo(100.0),
    );
  });

  for (final (size, scale, fontSize) in const [
    (Size(679, 922), 1.0, 20.0),
    (Size(390, 844), 1.0, 20.0),
    (Size(1280, 800), 1.0, 20.0),
    // Too short, wide and narrow, and tall but with large text.
    (Size(1366, 600), 1.0, 16.0),
    (Size(390, 664), 1.0, 14.0),
    (Size(390, 844), 1.5, 14.0),
  ]) {
    testWidgets('an example is $fontSize at $size with text at $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpListening(
        tester,
        client: client,
        store: store,
        size: size,
        child: AnalyticsPracticeExerciseExampleMessage(
          Future.value(_message(_learnerId)),
          langCode: 'zh',
          wordHelp: true,
        ),
      );
      final words = tester.widget<ExampleMessageWords>(
        find.byType(ExampleMessageWords),
      );
      expect(words.style!.fontSize, fontSize);
    });
  }

  testWidgets('a message whose sender was not recorded has no avatar', (
    tester,
  ) async {
    await pumpListening(tester, client: client, store: store, senderId: null);

    expect(find.byType(AudioPlayerWidget), findsOneWidget);
    expect(find.byType(Avatar), findsNothing);
  });

  for (final MapEntry(key: name, value: exercise) in otherExercises.entries) {
    testWidgets('the $name exercise shows the learner beside their message', (
      tester,
    ) async {
      await pumpListening(
        tester,
        client: client,
        store: store,
        child: otherExerciseMessage(exercise),
      );

      final avatar = find.byType(Avatar);
      expect(tester.widget<Avatar>(avatar).userId, client.userID);
      final sentence = tester.getRect(
        find.textContaining('茶', findRichText: true).first,
      );
      expect(tester.getRect(avatar).left, greaterThan(sentence.right));
    });
  }

  testWidgets('the transcript has its transcription upright and its '
      'translation in italics', (tester) async {
    await pumpListening(tester, client: client, store: store);
    await showTranscriptions(tester);
    expect(_seen(find.text(messageTranscription)), findsNothing);
    await answerAll(tester);

    FontStyle? styleOf(String text) =>
        tester.widget<Text>(_seen(find.text(text))).style!.fontStyle;
    expect(styleOf(messageTranscription), isNot(FontStyle.italic));
    expect(styleOf(messageTranslation), FontStyle.italic);
  });

  for (final size in const [Size(360, 740), Size(700, 900)]) {
    testWidgets('answering moves nothing on the page at $size', (tester) async {
      await pumpListening(tester, client: client, store: store, size: size);
      List<Offset> places() => [
        tester.getTopLeft(find.byType(AudioPlayerWidget)),
        for (final word in listeningWords.keys)
          tester.getTopLeft(_choice(word)),
        tester.getTopLeft(find.text('Show transcriptions')),
      ];
      final before = places();
      for (final token in _tokens) {
        await tester.tap(_choice(token.text.content));
      }
      // While the bubble grows, and after.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(places(), before);
      }
      expect(find.text(messageTranslation).hitTestable(), findsOneWidget);
    });
  }

  for (final still in [false, true]) {
    testWidgets('a transcript that opens out of view is scrolled to on a '
        'short screen, reduced motion $still', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: still);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpListening(
        tester,
        client: client,
        store: store,
        size: const Size(360, 420),
      );
      final page = _page(tester);
      page.jumpTo(page.maxScrollExtent);
      await tester.pump();
      expect(tester.getTopLeft(find.byType(AudioPlayerWidget)).dy, lessThan(0));

      await _answerInPlace(tester);
      expect(
        tester.getTopLeft(_seen(find.byType(ExampleMessageBubble))).dy,
        greaterThanOrEqualTo(0),
      );
      expect(find.text(messageTranslation).hitTestable(), findsOneWidget);

      // Only as the item is answered: the page is the learner's after that.
      page.jumpTo(page.maxScrollExtent);
      await tester.pump();
      final before = page.pixels;
      await showTranscriptions(tester);
      expect(page.pixels, greaterThanOrEqualTo(before));
    });
  }

  testWidgets('a transcript that opens in view scrolls nothing', (
    tester,
  ) async {
    await pumpListening(
      tester,
      client: client,
      store: store,
      size: const Size(360, 520),
    );
    final page = _page(tester);
    expect(page.maxScrollExtent, greaterThan(5));
    page.jumpTo(5);
    await tester.pump();
    await _answerInPlace(tester);
    expect(find.text(messageTranslation).hitTestable(), findsOneWidget);
    expect(page.pixels, 5);
  });

  testWidgets('an answered item starts its transcript at the side its '
      'language reads from, beside the wider player', (tester) async {
    Future<(Rect, Rect)> transcriptAndPlayer(String langCode) async {
      _listeningLangCode = langCode;
      await pumpListening(tester, client: client, store: store);
      await answerAll(tester);
      return (
        tester.getRect(_seen(find.byType(ExampleMessageWords))),
        tester.getRect(find.byType(AudioPlayerWidget)),
      );
    }

    addTearDown(() => _listeningLangCode = 'zh');
    final (leftToRight, player) = await transcriptAndPlayer('zh');
    expect(leftToRight.width, lessThan(player.width));
    expect(leftToRight.left, player.left);

    await tester.pumpWidget(const SizedBox());
    final (rightToLeft, samePlayer) = await transcriptAndPlayer('ar');
    expect(rightToLeft.right, samePlayer.right);
  });

  testWidgets('the player shows the length of the clip while it plays', (
    tester,
  ) async {
    await pumpListening(tester, client: client, store: store);

    // The pause button shows the clip is playing. It is one second in
    // ([_PlayingPlayer]), and the label is still the length.
    expect(find.byIcon(Icons.pause_outlined), findsOneWidget);
    expect(find.text('00:03'), findsOneWidget);
  });
}

/// Leaves out the unseen copy that holds the answered message's room.
Finder _seen(Finder finder) {
  final unseen = find
      .descendant(of: find.byKey(listeningRoomKey), matching: finder)
      .evaluate()
      .toSet();
  return find.byElementPredicate(
    (element) =>
        finder.evaluate().contains(element) && !unseen.contains(element),
  );
}

Finder _choice(String word) => find.byWidgetPredicate(
  (widget) => widget is AudioChoiceCard && widget.choiceId == word,
);

ScrollPosition _page(WidgetTester tester) =>
    Scrollable.of(tester.element(find.byType(AudioPlayerWidget))).position;

/// Picks every right word without moving the page to reach it.
Future<void> _answerInPlace(WidgetTester tester) async {
  for (final token in _tokens) {
    tester.widget<AudioChoiceCard>(_choice(token.text.content)).onPressed();
    await tester.pump();
  }
  await settle(tester);
}

/// The choices and their transcriptions; 我想喝茶 is the message.
const listeningWords = {
  '水': 'shuǐ',
  '想': 'xiǎng',
  '喝': 'hē',
  '咖啡': 'kāfēi',
  '我': 'wǒ',
  '茶': 'chá',
  '饭': 'fàn',
  '买': 'mǎi',
};

/// The language the listening item says its message is in; a test of a
/// right-to-left item sets it and puts it back.
var _listeningLangCode = 'zh';

const messageTranscription = 'wǒ xiǎng hē chá';
const messageTranslation = 'I want to drink tea';

final _tokens = [
  for (final (i, word) in ['我', '想', '喝', '茶'].indexed)
    PangeaToken(
      text: PangeaTokenText(content: word, offset: i, length: word.length),
      lemma: Lemma(text: word, saveVocab: true, form: word),
      pos: 'NOUN',
      morph: const {},
    ),
];

ExampleMessageInfo _message(String? senderId) => ExampleMessageInfo(
  exampleMessage: const [TextSpan(text: '我想喝茶')],
  tokens: _tokens,
  targetOffset: 2,
  source: senderId == null ? null : _sentBy(senderId),
);

ExampleMessageSource _sentBy(String senderId) => ExampleMessageSource(
  roomId: '!tea:fakeServer.notExisting',
  eventId: r'$clip',
  senderId: senderId,
  timestamp: DateTime(2026, 12, 7),
);

const _learnerId = '@test:fakeServer.notExisting';

/// Exercises that draw the same message without a player.
final otherExercises = <String, MultipleChoicePracticeExerciseModel>{
  'meaning': VocabMeaningPracticeExerciseModel(
    tokens: [_tokens[2]],
    langCode: 'zh',
    multipleChoiceContent: MultipleChoicePracticeExercise(
      choices: {'drink', 'eat'},
      answers: {'drink'},
    ),
  ),
  'grammar correction': GrammarErrorPracticeExerciseModel(
    tokens: [_tokens[2]],
    langCode: 'zh',
    multipleChoiceContent: MultipleChoicePracticeExercise(
      choices: {'喝', '吃'},
      answers: {'喝'},
    ),
    text: '我想吃茶',
    errorOffset: 2,
    errorLength: 1,
    eventID: r'$clip',
    translation: null,
    source: _sentBy(_learnerId),
  ),
};

/// The learner's own message as [exercise] draws it.
Widget otherExerciseMessage(MultipleChoicePracticeExerciseModel exercise) =>
    AnalyticsPracticeExerciseContent(
      analyticsPracticeExercise: exercise,
      showHint: false,
      exampleMessage: Future.value(_message(_learnerId)),
      playbackSpeedController: AudioPlaybackSpeedController(),
      isComplete: false,
    );

Future<SharedPreferences> setUpListeningTests() async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final tempDir = await Directory.systemTemp.createTemp('listening');
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => tempDir.path,
  );
  // The click sound of the tip's button.
  const click = 'xyz.luan/audioplayers';
  for (final channel in ['$click.global', '$click.global/events']) {
    messenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => 1);
  }
  messenger.setMockMethodCallHandler(const MethodChannel(click), (call) async {
    final id = (call.arguments as Map)['playerId'];
    messenger.setMockMethodCallHandler(
      MethodChannel('$click/events/$id'),
      (_) async => null,
    );
    return 1;
  });
  await GetStorage.init('env_override');
  dotenv.testLoad(mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'});
  // The transcription cache opens through the controller.
  MatrixState.pangeaController = FakePangeaController();
  for (final MapEntry(key: word, value: transcription) in {
    ...listeningWords,
    '我想喝茶': messageTranscription,
  }.entries) {
    await PTV2Repo.instance.setCached(
      PTRequest(surface: word, langCode: 'zh', userL1: 'en', userL2: 'zh'),
      PTResponse(
        pronunciations: [
          Pronunciation(transcription: transcription, ttsPhoneme: ''),
        ],
      ),
    );
  }
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

/// Lets fetches and animations land. The transcriptions shimmer while they
/// load, so pumpAndSettle never returns.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Presses Show transcriptions.
Future<void> showTranscriptions(WidgetTester tester) async {
  await tester.tap(find.text('Show transcriptions'));
  await _landCachedReads(tester);
}

/// Picks every right word, which opens the transcript under the player.
Future<void> answerAll(WidgetTester tester) async {
  for (final token in _tokens) {
    await tester.tap(find.text(token.text.content));
  }
  await _landCachedReads(tester);
}

/// The transcription cache was opened on the real clock
/// ([setUpListeningTests]), so its reads land only there.
Future<void> _landCachedReads(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await settle(tester);
}

/// Pumps the exercise in the real session view, or [child] in its place, on a
/// small phone.
Future<void> pumpListening(
  WidgetTester tester, {
  required Client client,
  required SharedPreferences store,
  Brightness brightness = Brightness.light,
  String? senderId = '@mei:fakeServer.notExisting',
  Size size = const Size(360, 740),
  Widget? child,
}) async {
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = size * 2.0;
  addTearDown(tester.view.reset);

  final practice = _ListeningPractice(senderId);
  await tester.pumpWidget(
    // The app hosts Matrix under its MaterialApp; the player clears banners
    // through the messenger above it.
    Directionality(
      textDirection: TextDirection.ltr,
      child: ScaffoldMessenger(
        child: WordCardTestMatrix(
          clients: [client],
          store: store,
          accessToken: 'syt_test_token',
          userController: _Learner(),
          child: Builder(
            builder: (context) {
              // The clip is already playing, so no real player is started: its
              // streams deadlock on the test's fake clock.
              Matrix.of(context)
                ..audioPlayer = _PlayingPlayer()
                ..voiceMessageEventId.value = r'$clip_practice';
              return MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: FluffyThemes.buildTheme(context, brightness),
                locale: const Locale('en'),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: Scaffold(
                  body: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8.0),
                      child:
                          child ??
                          OngoingAnalyticsPracticeSessionView(practice),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  await settle(tester);
}

class _ListeningPractice with Diagnosticable implements AnalyticsPracticeState {
  _ListeningPractice(this.senderId);

  final String? senderId;

  @override
  late final VocabAudioPracticeExerciseModel practiceExercise =
      VocabAudioPracticeExerciseModel(
        tokens: _tokens,
        langCode: _listeningLangCode,
        multipleChoiceContent: MultipleChoicePracticeExercise(
          choices: listeningWords.keys.toSet(),
          answers: {'我', '想', '喝', '茶'},
        ),
        roomId: '!tea:fakeServer.notExisting',
        eventId: r'$clip',
        exampleMessage: _message(senderId),
      );

  @override
  late final ExerciseNotifier practiceExerciseState = ValueNotifier(
    AsyncState.loaded(practiceExercise),
  );

  @override
  final AnalyticsPracticeNotifier notifier = AnalyticsPracticeNotifier();

  @override
  final AnalyticsPracticeDataService data = _Clip();

  @override
  final PracticeSessionController session = PracticeSessionController();

  @override
  final AudioPlaybackSpeedController audioPlaybackSpeedController =
      AudioPlaybackSpeedController();

  @override
  AnalyticsPractice get widget => AnalyticsPractice(
    type: ConstructTypeEnum.vocab,
    closeIcon: Icons.close,
    closeTooltip: '',
    close: () {},
  );

  @override
  Future<ExampleMessageInfo?> get exampleMessage async =>
      practiceExercise.exampleMessage;

  @override
  EmojiHints? emojiHints(MultipleChoicePracticeExerciseModel exercise) => null;

  @override
  void onHintPressed() => notifier.toggleShowHint();

  @override
  Future<void> onSelectChoice(String choiceContent) async =>
      notifier.selectChoice(choiceContent);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PlayingPlayer implements AudioPlayer {
  @override
  bool get playing => true;

  @override
  double get speed => 1.0;

  @override
  Duration get position => const Duration(seconds: 1);

  @override
  Duration get duration => const Duration(milliseconds: 3200);

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<PlayerState> get playerStateStream => const Stream.empty();

  @override
  Future<void> play() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Clip extends AnalyticsPracticeDataService {
  @override
  PangeaAudioFile? getAudioFile(MultipleChoicePracticeExerciseModel exercise) =>
      PangeaAudioFile(
        bytes: Uint8List(0),
        name: 'clip.mp3',
        duration: 3200,
        waveform: [
          for (var i = 0; i < AudioPlayerWidget.wavesCount; i++)
            200 + (i * 337) % 800,
        ],
        tokens: null,
      );

  @override
  String? getAudioTranslation(MultipleChoicePracticeExerciseModel exercise) =>
      messageTranslation;
}

/// Learning Chinese, with no tip dismissed yet.
class _Learner implements UserController {
  @override
  final Completer<void> initCompleter = Completer<void>()..complete();

  @override
  Profile profile = Profile(
    userSettings: UserSettings(),
    instructionSettings: InstructionSettings(instructions: {}),
  );

  @override
  Future<void> updateProfile(
    Profile Function(Profile) update, {
    waitForDataInSync = false,
  }) async => profile = update(profile);

  @override
  String get accessToken => 'syt_test_token';

  @override
  String get userL1Code => 'en';

  @override
  String get userL2Code => 'zh';

  @override
  LanguageModel get userL2 =>
      LanguageModel(langCode: 'zh', displayName: 'Chinese');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
