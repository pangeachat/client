import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/highlight_style.dart';

PangeaToken _token(String text, int offset, {bool saveVocab = true}) =>
    PangeaToken(
      text: PangeaTokenText(content: text, offset: offset, length: text.length),
      lemma: Lemma(text: text.toLowerCase(), saveVocab: saveVocab, form: text),
      pos: 'NOUN',
      morph: const {},
    );

/// "… el gato come pan." cut from a longer message at offset 10, with "gato"
/// as the practised word.
ExampleMessageInfo _info({List<PangeaToken>? tokens}) => ExampleMessageInfo(
  exampleMessage: const [
    TextSpan(text: ExampleMessageUtil.ellipsisBefore),
    TextSpan(text: 'el '),
    TextSpan(
      text: 'gato',
      style: TextStyle(fontWeight: FontWeight.bold),
    ),
    TextSpan(text: ' come pan.'),
  ],
  textOffset: 10,
  tokens:
      tokens ??
      [
        _token('el', 10),
        _token('gato', 13),
        _token('come', 18),
        _token('pan', 23),
        _token('.', 26, saveVocab: false),
      ],
  targetOffset: 13,
);

Future<List<InlineSpan>> _pumpSpans(
  WidgetTester tester,
  ExampleMessageInfo info, {
  bool wordHelp = true,
  Set<String>? highlightWords,
  TextStyle? style,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ExampleMessageWords(
          info: info,
          langCode: 'es',
          wordHelp: wordHelp,
          highlightWords: highlightWords,
          style: style,
        ),
      ),
    ),
  );
  final richText = tester.widget<RichText>(
    find
        .descendant(
          of: find.byType(ExampleMessageWords),
          matching: find.byType(RichText),
        )
        .first,
  );
  return (richText.text as TextSpan).children!;
}

String _plain(List<InlineSpan> spans) =>
    spans.map((span) => span is TextSpan ? span.text ?? '' : '[word]').join();

void main() {
  testWidgets('every word, the practised one too, opens a word card', (
    tester,
  ) async {
    final spans = await _pumpSpans(tester, _info());

    // el, gato, come and pan are tappable, gato in the target highlight, and
    // the full stop is no word and stays text.
    expect(spans.whereType<WidgetSpan>(), hasLength(4));
    expect(_plain(spans), '… [word] [word] [word] [word].');
    expect(find.byType(InkWell), findsNWidgets(4));
    final target = tester.widget<RichText>(
      find.text('gato', findRichText: true),
    );
    var bold = false;
    target.text.visitChildren((span) {
      bold |= span.style?.fontWeight == FontWeight.bold;
      return true;
    });
    expect(bold, isTrue, reason: 'the practised word is bold');
    expect(
      find.ancestor(
        of: find.text('gato', findRichText: true),
        matching: find.byType(HighlightBox),
      ),
      findsOneWidget,
    );
  });

  testWidgets('every word sits on the baseline of the text around it', (
    tester,
  ) async {
    // The words are widgets among plain punctuation and spaces. Placed by
    // its box, the bold practised word sat lower than its sentence (#10339).
    // A line taller than its font, as the bubble's is, so a word that lost
    // its baseline and fell back to its box would sit off the text.
    final spans = await _pumpSpans(
      tester,
      _info(),
      style: const TextStyle(fontSize: 16, height: 1.5),
    );

    for (final span in spans.whereType<WidgetSpan>()) {
      expect(span.alignment, PlaceholderAlignment.baseline);
      expect(span.baseline, TextBaseline.alphabetic);
    }
    // Each word's widget reports its text's baseline, so none falls back to
    // its box: every word starts level with the full stop, which is plain
    // text of the sentence itself.
    double glyphTop(RenderParagraph paragraph, int start, int end) => paragraph
        .localToGlobal(
          Offset(
            0,
            paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: start, extentOffset: end),
                )
                .single
                .top,
          ),
        )
        .dy;
    final sentence = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byType(ExampleMessageWords),
            matching: find.byType(RichText),
          )
          .first,
    );
    final end = sentence.text.toPlainText().length;
    final textTop = glyphTop(sentence, end - 1, end);
    for (final word in ['el', 'gato', 'come', 'pan']) {
      expect(
        glyphTop(
          tester.renderObject<RenderParagraph>(
            find.text(word, findRichText: true),
          ),
          0,
          word.length,
        ),
        moreOrLessEquals(textTop),
        reason: word,
      );
    }
  });

  testWidgets('a listening transcript highlights every word it asked for', (
    tester,
  ) async {
    await _pumpSpans(tester, _info(), highlightWords: {'el', 'come'});

    bool highlighted(String word) => find
        .ancestor(
          of: find.text(word, findRichText: true),
          matching: find.byType(HighlightBox),
        )
        .evaluate()
        .isNotEmpty;
    expect(highlighted('el'), isTrue);
    expect(highlighted('come'), isTrue);
    expect(highlighted('gato'), isFalse, reason: 'not the one target');
    expect(highlighted('pan'), isFalse);
  });

  testWidgets('grammar practice keeps the stored text', (tester) async {
    final spans = await _pumpSpans(tester, _info(), wordHelp: false);

    expect(spans.whereType<WidgetSpan>(), isEmpty);
    expect(_plain(spans), '… el gato come pan.');
  });

  testWidgets('an example stored without tokens shows plain text', (
    tester,
  ) async {
    final spans = await _pumpSpans(tester, _info(tokens: const []));

    expect(spans.whereType<WidgetSpan>(), isEmpty);
    expect(_plain(spans), '… el gato come pan.');
  });

  testWidgets('tokens that do not fit the text fall back to plain text', (
    tester,
  ) async {
    final spans = await _pumpSpans(
      tester,
      _info(tokens: [_token('perro', 13)]),
    );

    expect(spans.whereType<WidgetSpan>(), isEmpty);
    expect(_plain(spans), '… el gato come pan.');
  });

  test('the example keeps its tokens and target through a stored session', () {
    final restored = ExampleMessageInfo.fromJson(_info().toJson());

    expect(restored.tokens.map((t) => t.text.content), [
      'el',
      'gato',
      'come',
      'pan',
      '.',
    ]);
    expect(restored.tokens[2].text.offset, 18);
    expect(restored.targetOffset, 13);
  });

  testWidgets('heard and missed words are marked by more than colour', (
    tester,
  ) async {
    await tester.pumpWidget(
      Column(
        children: [
          exampleWordTint(color: Colors.green, child: const SizedBox()),
          exampleWordTint(
            color: Colors.green,
            mark: ExampleWordMark.heard,
            child: const SizedBox(),
          ),
          exampleWordTint(
            color: Colors.amber,
            mark: ExampleWordMark.missed,
            child: const SizedBox(),
          ),
        ],
      ),
    );
    final borders = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((b) => (b.decoration as BoxDecoration).border)
        .toList();
    expect(borders[0], isNull);
    expect(borders[1], isA<Border>().having((b) => b.top.width, 'top', 1.5));
    expect(
      borders[2],
      isA<Border>().having((b) => b.top, 'top', BorderSide.none),
    );
  });

  testWidgets('a screen reader gets the sentence whole', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpSpans(tester, _info());
    expect(find.bySemanticsLabel('… el gato come pan.'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a right-to-left example keeps its word order', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExampleMessageWords(
            info: _info(),
            langCode: 'ar',
            wordHelp: true,
          ),
        ),
      ),
    );
    final richText = tester.widget<RichText>(
      find
          .descendant(
            of: find.byType(ExampleMessageWords),
            matching: find.byType(RichText),
          )
          .first,
    );
    expect(richText.textDirection, TextDirection.rtl);
    expect(exampleTextDirection('es'), TextDirection.ltr);
  });
}
