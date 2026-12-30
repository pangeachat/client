import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import 'package:fluffychat/routes/chat/calls/transcript_tokens.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'get_test_client.dart';
import 'word_card_test_matrix.dart';

/// The word card keeps clear of what it was opened from on the other
/// surfaces that open it without the chat toolbar: a call transcript (the
/// card clears the whole stretch of text, not only the tapped word's line)
/// and an activity's vocab chips (the card clears the chip). At a large
/// device text size the card is drawn at its own size, not scaled again by
/// the text it was tapped in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const gap = AppConfig.wordCardGap;

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('card_surfaces');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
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

  Future<void> pump(
    WidgetTester tester,
    Widget body, {
    Size screen = const Size(390, 844),
    double textScale = 1.0,
    TextDirection direction = TextDirection.ltr,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = screen;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WordCardTestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Scaffold(body: body),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tapAt(
      tester.getCenter(find.text(text, findRichText: true).first),
    );
    await tester.pump();
    await tester.pump();
  }

  Rect cardRect(WidgetTester tester) =>
      tester.getRect(find.byType(WordZoomWidget));

  group('call transcript', () {
    final words = [for (var i = 0; i < 20; i++) 'palabra$i'];
    final text = words.join(' ');
    final tokens = <PangeaToken>[];
    var offset = 0;
    for (final w in words) {
      tokens.add(
        PangeaToken(
          text: PangeaTokenText(content: w, offset: offset, length: w.length),
          lemma: Lemma(text: w, saveVocab: true, form: w),
          pos: 'NOUN',
          morph: const {},
        ),
      );
      offset += w.length + 1;
    }
    Widget transcript(Alignment at) => Padding(
      padding: const EdgeInsets.all(16),
      child: Align(
        alignment: at,
        child: TranscriptTokens(
          text: text,
          langCode: 'es',
          tokenize: (_, _) async => TokensResponseModel(
            tokens: tokens,
            lang: 'es',
            detections: const <LanguageDetectionModel>[],
          ),
        ),
      ),
    );
    Rect paragraph(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(TranscriptTokens),
            matching: find.byType(RichText),
          )
          .first,
    );

    for (final direction in TextDirection.values) {
      testWidgets(
        '${direction.name}: a word low in the stretch opens above all of it',
        (tester) async {
          await pump(
            tester,
            transcript(Alignment.bottomCenter),
            direction: direction,
          );
          await tapText(tester, words.last);
          final text = paragraph(tester);
          expect(text.height, greaterThan(40), reason: 'several lines');
          expect(cardRect(tester).bottom, closeTo(text.top - gap, 0.01));
          await tester.pump(const Duration(seconds: 1));
        },
      );

      testWidgets(
        '${direction.name}: a word high in the stretch near the top opens '
        'below all of it',
        (tester) async {
          await pump(
            tester,
            transcript(Alignment.topCenter),
            direction: direction,
          );
          await tapText(tester, words.first);
          expect(
            cardRect(tester).top,
            closeTo(paragraph(tester).bottom + gap, 0.01),
          );
          await tester.pump(const Duration(seconds: 1));
        },
      );
    }

    testWidgets('at 200% device text the card is drawn at its own size', (
      tester,
    ) async {
      await pump(
        tester,
        transcript(Alignment.bottomCenter),
        screen: const Size(820, 1180),
        textScale: 2.0,
      );
      await tapText(tester, words.last);
      final card = cardRect(tester);
      // The card's own height at this text size, not that again doubled by
      // the paragraph the word is set in.
      expect(card.height, closeTo(AppConfig.toolbarMaxHeight * 2, 0.01));
      expect(card.width, lessThanOrEqualTo(AppConfig.toolbarMinWidth));
      expect(card.bottom, closeTo(paragraph(tester).top - gap, 0.01));
      await tester.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('at 200% device text only the card as drawn takes taps', (
    tester,
  ) async {
    final words = ['hola', 'mundo', 'bonito'];
    await pump(
      tester,
      Align(
        alignment: Alignment.bottomLeft,
        child: TranscriptTokens(
          text: words.join(' '),
          langCode: 'es',
          tokenize: (_, _) async => TokensResponseModel(
            tokens: [
              for (final (i, w) in words.indexed)
                PangeaToken(
                  text: PangeaTokenText(
                    content: w,
                    offset: words.take(i).fold(0, (a, b) => a + b.length + 1),
                    length: w.length,
                  ),
                  lemma: Lemma(text: w, saveVocab: true, form: w),
                  pos: 'NOUN',
                  morph: const {},
                ),
            ],
            lang: 'es',
            detections: const <LanguageDetectionModel>[],
          ),
        ),
      ),
      screen: const Size(1200, 1180),
      textScale: 2.0,
    );
    await tapText(tester, 'hola');
    final card = cardRect(tester);
    expect(find.byType(WordZoomWidget), findsOneWidget);
    // Inside where a card drawn twice its size would reach, outside the card.
    await tester.tapAt(Offset(card.right + 40, card.center.dy));
    await tester.pump();
    await tester.pump();
    expect(find.byType(WordZoomWidget), findsNothing, reason: 'tap dismissed');
    await tester.pump(const Duration(seconds: 1));
  });

  group('activity vocab chips', () {
    const targetId = 'placement-vocab';
    final vocab = [
      Vocab(lemma: 'perro', pos: 'NOUN'),
      Vocab(lemma: 'gato', pos: 'NOUN'),
    ];
    Widget chips(Alignment at) => Padding(
      padding: const EdgeInsets.all(16),
      child: Align(
        alignment: at,
        child: ActivityVocabWidget(
          vocab: vocab,
          langCode: 'es',
          targetId: targetId,
          activityLangCode: 'es',
          usedVocab: null,
          roomId: null,
        ),
      ),
    );
    Rect chipRect(WidgetTester tester) {
      final box = MatrixState.pAnyState.getRenderBox('$targetId-perro')!;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    testWidgets('a chip near the top opens its card below it', (tester) async {
      await pump(tester, chips(Alignment.topLeft));
      await tapText(tester, 'perro');
      await tester.pump();
      expect(cardRect(tester).top, closeTo(chipRect(tester).bottom + gap, .01));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a chip lower down opens its card above it', (tester) async {
      await pump(tester, chips(Alignment.bottomLeft));
      await tapText(tester, 'perro');
      await tester.pump();
      expect(cardRect(tester).bottom, closeTo(chipRect(tester).top - gap, .01));
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
