import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/right_to_left_word_flow.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/listening_transcript.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/highlight_style.dart';
import 'reading_order.dart';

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
    // The full stop is drawn inside the last word's span, so no line breaks
    // between them.
    expect(_plain(spans), '… [word] [word] [word] [word]');
    expect(find.text('.', findRichText: true), findsOneWidget);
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
    // its box: every word, and the full stop drawn beside the last, starts
    // level with the opening ellipsis, which is plain text of the sentence.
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
    final textTop = glyphTop(sentence, 0, 1);
    for (final word in ['el', 'gato', 'come', 'pan', '.']) {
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

  group('joinExamplePunctuation', () {
    WidgetSpan word(String text) => WidgetSpan(child: Text(text));

    /// The spans as text, each word span in brackets with the punctuation
    /// drawn inside it.
    Future<String> joined(WidgetTester tester, List<InlineSpan> spans) async {
      final result = joinExamplePunctuation(
        spans,
        style: const TextStyle(),
        textDirection: TextDirection.ltr,
      );
      await tester.pumpWidget(
        MaterialApp(home: Text.rich(TextSpan(children: result))),
      );
      final out = StringBuffer();
      for (final span in result) {
        if (span is TextSpan) {
          out.write(span.text);
          continue;
        }
        final texts = <String>[];
        void visit(Element element) {
          final widget = element.widget;
          if (widget is RichText) texts.add(widget.text.toPlainText());
          element.visitChildren(visit);
        }

        final holder = find.byWidget((span as WidgetSpan).child);
        tester.element(holder).visitChildren(visit);
        out.write('[${texts.join()}]');
      }
      return out.toString();
    }

    testWidgets('punctuation after a word is drawn with it', (tester) async {
      expect(
        await joined(tester, [word('a'), const TextSpan(text: '.')]),
        '[a.]',
      );
      expect(
        await joined(tester, [
          word('a'),
          const TextSpan(text: ', '),
          word('b'),
        ]),
        '[a,] [b]',
      );
      // A full stop that is its own token, then the cut's ellipsis.
      expect(
        await joined(tester, [
          word('a'),
          const TextSpan(text: '.'),
          const TextSpan(text: '…'),
        ]),
        '[a.…]',
      );
    });

    testWidgets('punctuation set apart by a space or the start is drawn with '
        'the word after it', (tester) async {
      expect(
        await joined(tester, [const TextSpan(text: '¿'), word('a')]),
        '[¿a]',
      );
      expect(
        await joined(tester, [
          word('a'),
          const TextSpan(text: ' ('),
          word('b'),
          const TextSpan(text: ')'),
        ]),
        '[a] [(b)]',
      );
      expect(
        await joined(tester, [
          const TextSpan(text: '… '),
          const TextSpan(text: '¿'),
          word('a'),
          const TextSpan(text: '?'),
        ]),
        '… [¿a?]',
      );
    });

    testWidgets('punctuation with no space on either side goes with the word '
        'before it', (tester) async {
      expect(
        await joined(tester, [word('a'), const TextSpan(text: '，'), word('b')]),
        '[a，][b]',
      );
      expect(
        await joined(tester, [word('a'), const TextSpan(text: '-'), word('b')]),
        '[a-][b]',
      );
    });

    testWidgets('an opening quote or bracket goes with the word after it, '
        'with or without a space', (tester) async {
      expect(
        await joined(tester, [
          word('说'),
          const TextSpan(text: '：“'),
          word('你好'),
          const TextSpan(text: '”。'),
        ]),
        '[说：][“你好”。]',
      );
    });

    testWidgets('a mark after a no-break space stays with its word', (
      tester,
    ) async {
      expect(
        await joined(tester, [word('va'), const TextSpan(text: '\u00A0?')]),
        '[va\u00A0?]',
      );
      // After an ordinary space the mark can wrap, as it would in plain text.
      expect(
        await joined(tester, [word('va'), const TextSpan(text: ' ?')]),
        '[va] ?',
      );
    });

    testWidgets('emoji are not joined, and a long run of marks is cut short', (
      tester,
    ) async {
      expect(
        await joined(tester, [word('bien'), const TextSpan(text: '😀😀')]),
        '[bien]😀😀',
      );
      expect(
        await joined(tester, [word('bien'), const TextSpan(text: '........')]),
        '[bien...].....',
      );
      // A mark an emoji is built on is left whole, as plain text.
      expect(
        await joined(tester, [word('bien'), const TextSpan(text: '‼️')]),
        '[bien]‼️',
      );
    });

    testWidgets('a closing quote that Unicode calls opening stays with its '
        'word', (tester) async {
      // German closes with “, and Danish-style guillemets with «.
      expect(
        await joined(tester, [
          word('sagt'),
          const TextSpan(text: ' „'),
          word('Hallo'),
          const TextSpan(text: '“.'),
        ]),
        '[sagt] [„Hallo“.]',
      );
      expect(
        await joined(tester, [
          word('sagt'),
          const TextSpan(text: ' »'),
          word('hej'),
          const TextSpan(text: '« '),
          word('nu'),
        ]),
        '[sagt] [»hej«] [nu]',
      );
    });

    testWidgets('spaces and plain words are left alone', (tester) async {
      expect(
        await joined(tester, [word('a'), const TextSpan(text: ' '), word('b')]),
        '[a] [b]',
      );
      expect(
        await joined(tester, [
          word('a'),
          const TextSpan(text: ' 3, '),
          word('b'),
        ]),
        '[a] 3, [b]',
      );
      expect(
        await joined(tester, [word('a'), const TextSpan(text: '三'), word('b')]),
        '[a]三[b]',
      );
    });
  });

  testWidgets('a full stop never wraps alone onto the next line', (
    tester,
  ) async {
    const style = TextStyle(fontSize: 16);
    // Every width from just wide enough for "pan." (four 16 px test-font
    // letters) to wide enough for the sentence, so some leave room on a line
    // for the last word and not for its full stop.
    for (var width = 68.0; width <= 320; width += 4) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: ExampleMessageWords(
                  info: _info(),
                  langCode: 'es',
                  wordHelp: true,
                  style: style,
                ),
              ),
            ),
          ),
        ),
      );
      final lastWord = tester.getRect(find.text('pan', findRichText: true));
      final fullStop = tester.getRect(find.text('.', findRichText: true));
      expect(
        fullStop.top,
        moreOrLessEquals(lastWord.top),
        reason: 'at width $width the full stop left its word\'s line',
      );
      expect(fullStop.left, moreOrLessEquals(lastWord.right));
    }
  });

  testWidgets('a word wider than the bubble wraps with its full stop and '
      'does not overflow', (tester) async {
    for (final (text, scale) in [
      ('Geschwindigkeitsbegrenzung', 1.0),
      ('Verantwortung', 2.0),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 220,
                  child: ExampleMessageWords(
                    info: ExampleMessageInfo(
                      exampleMessage: [TextSpan(text: 'die $text.')],
                      textOffset: 0,
                      tokens: [
                        _token('die', 0),
                        _token(text, 4),
                        _token('.', 4 + text.length, saveVocab: false),
                      ],
                      targetOffset: 4,
                    ),
                    langCode: 'de',
                    wordHelp: true,
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: text);
      expect(
        tester.getSize(find.byType(ExampleMessageWords)).width,
        lessThanOrEqualTo(220),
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

  testWidgets('a right-to-left example reads in the order of its plain text '
      'on every line', (tester) async {
    // A paragraph draws inline widgets left to right whatever its direction,
    // so the words of an Arabic example, which are widgets, read backwards
    // within each line (#10356).
    const sentence = 'هل تتكلم العربية؟ نعم، قليلا.';
    const words = ['هل', 'تتكلم', 'العربية', 'نعم', 'قليلا'];
    const style = TextStyle(fontSize: 16, height: 1.5);
    const width = 150.0;
    final info = ExampleMessageInfo(
      exampleMessage: const [TextSpan(text: sentence)],
      tokens: [
        for (final word in words) _token(word, sentence.indexOf(word)),
        for (final mark in ['؟', '،', '.'])
          _token(mark, sentence.indexOf(mark), saveVocab: false),
      ]..sort((a, b) => a.text.offset.compareTo(b.text.offset)),
      targetOffset: sentence.indexOf('تتكلم'),
    );

    // Where the plain text puts each word: its line.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Text(
                sentence,
                style: style,
                textDirection: TextDirection.rtl,
              ),
            ),
          ),
        ),
      ),
    );
    final plain = tester.renderObject<RenderParagraph>(
      find.text(sentence, findRichText: true),
    );
    final lineTops = <double>[];
    final plainLines = [
      for (final word in words)
        () {
          final start = sentence.indexOf(word);
          final top = plain
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + word.length,
                ),
              )
              .first
              .top;
          if (!lineTops.contains(top)) lineTops.add(top);
          return lineTops.indexOf(top);
        }(),
    ];
    expect(plainLines.last, greaterThan(0), reason: 'the sentence wraps');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ExampleMessageWords(
                info: info,
                langCode: 'ar',
                wordHelp: true,
                style: style,
              ),
            ),
          ),
        ),
      ),
    );
    final example = find.byType(ExampleMessageWords);
    expect(
      rightToLeftWordLines(tester, words, within: example),
      plainLines,
      reason: 'each word is on the line the plain text puts it on',
    );

    // Each line starts at the right edge of the sentence's block, which is
    // as wide as its longest line, and no word is cut off.
    final box = tester.getRect(
      find.descendant(of: example, matching: find.byType(RightToLeftWordFlow)),
    );
    final firstWord = tester.getRect(
      find.descendant(
        of: example,
        matching: find.text(words.first, findRichText: true),
      ),
    );
    expect(firstWord.right, box.right);
    expect(box.width, lessThanOrEqualTo(width));

    // Every word and mark of a line stands on one baseline (#10339), and a
    // mark is drawn at the end of its word: to its left.
    Rect glyphs(String text) => tester.getRect(
      find.descendant(
        of: example,
        matching: find.text(text, findRichText: true),
      ),
    );
    expect(glyphs('؟').top, glyphs('العربية').top);
    expect(glyphs('؟').right, lessThanOrEqualTo(glyphs('العربية').left));
    expect(glyphs('.').top, glyphs('قليلا').top);
    expect(glyphs('.').right, lessThanOrEqualTo(glyphs('قليلا').left));
    final lineOf = rightToLeftWordLines(tester, words, within: example);
    for (var i = 1; i < words.length; i++) {
      if (lineOf[i] == lineOf[i - 1]) {
        expect(
          glyphs(words[i]).top,
          glyphs(words[i - 1]).top,
          reason: '"${words[i]}" stands level with "${words[i - 1]}"',
        );
      }
    }

    // The words are still the sentence's: each opens its card.
    expect(
      find.descendant(of: example, matching: find.byType(InkWell)),
      findsNWidgets(words.length),
    );
    expect(exampleTextDirection('es'), TextDirection.ltr);
  });

  testWidgets('a right-to-left example grows with the device text size as a '
      'left-to-right one does', (tester) async {
    // Where each is drawn, not its own layout size: a paragraph scales an
    // inline widget by a transform, which only the drawn rectangle shows.
    Future<List<Size>> sizes(String langCode, double scale) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: ExampleMessageWords(
                info: _info(),
                langCode: langCode,
                wordHelp: true,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ),
        ),
      );
      return [
        for (final text in ['come', '.'])
          tester.getRect(find.text(text, findRichText: true)).size,
      ];
    }

    for (final scale in [1.0, 2.0]) {
      final rightToLeft = await sizes('ar', scale);
      final leftToRight = await sizes('es', scale);
      for (var i = 0; i < rightToLeft.length; i++) {
        expect(
          rightToLeft[i].width,
          moreOrLessEquals(leftToRight[i].width, epsilon: 0.01),
        );
        expect(
          rightToLeft[i].height,
          moreOrLessEquals(leftToRight[i].height, epsilon: 0.01),
        );
      }
    }
    final once = await sizes('ar', 1);
    final twice = await sizes('ar', 2);
    for (var i = 0; i < once.length; i++) {
      expect(
        twice[i].width,
        moreOrLessEquals(once[i].width * 2, epsilon: 0.01),
      );
    }
  });
  testWidgets('a listening transcript narrower than its translation starts '
      'at the side its language reads from', (tester) async {
    Future<void> pump(String langCode) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ListeningTranscript(
              example: _info(),
              langCode: langCode,
              translation: 'A translation that is a good deal wider than it',
              showHint: false,
              textColor: Colors.black,
              answerWords: const {},
            ),
          ),
        ),
      ),
    );
    Rect transcript() => tester.getRect(find.byType(ExampleMessageWords));
    Rect translation() => tester.getRect(
      find.text('A translation that is a good deal wider than it'),
    );

    await pump('ar');
    expect(transcript().width, lessThan(translation().width));
    expect(transcript().right, translation().right);
    await pump('es');
    expect(transcript().left, translation().left);
  });
}
