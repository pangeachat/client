import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/highlight_style.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';
import 'package:fluffychat/routes/chat/html_message.dart';
import 'package:fluffychat/routes/chat/html_message_parse_cache.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_message_toolbar_host.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// A right-to-left message wraps right-to-left, before and after its tokens
/// arrive (#10075). The app lays its own chrome out left-to-right, so the
/// message must set its direction itself; it used to reverse its words
/// instead, which put the first word alone on the last line at the left.

/// (text, part of speech) in reading order: two sentences, long enough to
/// wrap in [_width].
const _arabic = [
  ('في', 'ADP'),
  (' ', null),
  ('البيت', 'NOUN'),
  (' ', null),
  ('رأيت', 'VERB'),
  (' ', null),
  ('قطة', 'NOUN'),
  ('.', 'PUNCT'),
  (' ', null),
  ('رأيت', 'VERB'),
  (' ', null),
  ('كلبا', 'NOUN'),
  (' ', null),
  ('أيضا', 'ADV'),
  ('.', 'PUNCT'),
];

const _hebrew = [
  ('בבית', 'ADP'),
  (' ', null),
  ('ראיתי', 'VERB'),
  (' ', null),
  ('חתול', 'NOUN'),
  ('.', 'PUNCT'),
  (' ', null),
  ('ראיתי', 'VERB'),
  (' ', null),
  ('גם', 'ADV'),
  (' ', null),
  ('כלב', 'NOUN'),
  ('.', 'PUNCT'),
];

const double _width = 160;

void main() {
  late Client client;
  late Room room;
  late Timeline timeline;

  setUp(() async {
    HtmlMessageParseCache.clear();
    MatrixState.pangeaController = FakePangeaController();
    client = await getTestClient();
    client.backgroundSync = false;
    client.abortSync();
    room = Room(id: '!rtl:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
  });

  tearDown(() async {
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  String bodyOf(List<(String, String?)> parts) => parts.map((p) => p.$1).join();

  List<PangeaToken> tokensOf(List<(String, String?)> parts) {
    final tokens = <PangeaToken>[];
    var offset = 0;
    for (final (text, pos) in parts) {
      if (pos != null) {
        tokens.add(
          PangeaToken.fromJson({
            'text': {'content': text, 'offset': offset, 'length': text.length},
            'lemma': {'text': text, 'save_vocab': pos != 'PUNCT', 'form': text},
            'pos': pos,
            'morph': <String, dynamic>{},
          }),
        );
      }
      offset += text.length;
    }
    return tokens;
  }

  /// A received message in [langCode]: with [withTokens] false it is the
  /// bot's first, plain-text phase — no tokens yet, only the detection.
  Future<void> pump(
    WidgetTester tester,
    List<(String, String?)> parts,
    String langCode, {
    required bool withTokens,
    String? html,
    double? width = _width,
    double fontSize = 16,
    Set<String>? vocabLemmas,
  }) async {
    final body = bodyOf(parts);
    final event = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId:
            '\$rtl-$langCode-$withTokens-${(html ?? body).hashCode}:fakeServer.notExisting',
        senderId: '@bot:fakeServer.notExisting',
        originServerTs: DateTime.now(),
        content: {
          'msgtype': 'm.text',
          'body': body,
          MessageConstants.tokensSent: PangeaMessageTokens(
            tokens: withTokens ? tokensOf(parts) : const [],
            detections: [
              LanguageDetectionModel(langCode: langCode, confidence: 1),
            ],
          ).toJson(),
        },
        room: room,
      ),
      timeline: timeline,
      ownMessage: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        // The app forces its chrome left-to-right; so does this host.
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                // Null [width]: as wide as the message needs, up to [_width],
                // as in a chat bubble.
                constraints: width == null
                    ? const BoxConstraints(maxWidth: _width)
                    : BoxConstraints.tightFor(width: width),
                child: HtmlMessage(
                  html: html ?? body,
                  room: room,
                  fontSize: fontSize,
                  linkStyle: const TextStyle(),
                  onOpen: (_) {},
                  event: event.event,
                  pangeaMessageEvent: event,
                  controller: FakeMessageToolbarHost(room),
                  vocabLemmas: vocabLemmas,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The right edge every line must end at: the message's own right edge.
  double messageRight(WidgetTester tester) =>
      tester.getRect(find.byType(HtmlMessage)).right;

  /// The paragraph that draws [text] as plain text.
  RenderParagraph paragraphOf(WidgetTester tester, String text) =>
      tester.renderObject(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == text,
        ),
      );

  /// Each line's right edge, in global coordinates.
  List<double> lineRightEdges(WidgetTester tester, RenderParagraph p) {
    final origin = p.localToGlobal(Offset.zero);
    final boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length),
    );
    final byLine = <double, double>{};
    for (final box in boxes) {
      final top = box.top.roundToDouble();
      byLine[top] = max(byLine[top] ?? 0, box.right + origin.dx);
    }
    return (byLine.keys.toList()..sort()).map((k) => byLine[k]!).toList();
  }

  List<Rect> tokenRects(WidgetTester tester) => [
    for (final e in find.byType(UnderlineText).evaluate())
      tester.getRect(find.byWidget(e.widget)),
  ];

  for (final (name, parts, langCode) in [
    ('Arabic', _arabic, 'ar'),
    ('Hebrew', _hebrew, 'he'),
  ]) {
    testWidgets('$name plain text: every wrapped line sits at the right', (
      tester,
    ) async {
      await pump(tester, parts, langCode, withTokens: false);
      final p = paragraphOf(tester, bodyOf(parts));
      expect(p.textDirection, TextDirection.rtl);
      final edges = lineRightEdges(tester, p);
      expect(edges.length, greaterThan(1), reason: 'the message must wrap');
      for (final edge in edges) {
        expect(edge, closeTo(messageRight(tester), 1));
      }
    });

    testWidgets('$name keeps its height when its tokens arrive', (
      tester,
    ) async {
      await pump(tester, parts, langCode, withTokens: false);
      final plain = tester.getSize(find.byType(HtmlMessage)).height;
      await pump(tester, parts, langCode, withTokens: true);
      final tokenized = tester.getSize(find.byType(HtmlMessage)).height;
      expect(tokenized, closeTo(plain, 1));
    });

    testWidgets('$name keeps its bubble width when its tokens arrive', (
      tester,
    ) async {
      // The first is the bot's plain text, before its tokens arrive (#10160).
      // At this size no line fills the bubble exactly.
      await pump(
        tester,
        parts,
        langCode,
        withTokens: false,
        width: null,
        fontSize: 15,
      );
      final plain = tester.getSize(find.byType(HtmlMessage));
      expect(plain.height, greaterThan(40), reason: 'the message must wrap');
      await pump(
        tester,
        parts,
        langCode,
        withTokens: true,
        width: null,
        fontSize: 15,
      );
      final tokenized = tester.getSize(find.byType(HtmlMessage));
      expect(tokenized.width, closeTo(plain.width, 1));
    });

    testWidgets('$name lines have one height, whatever fonts are on them', (
      tester,
    ) async {
      // With real fonts, a line of Arabic letters and Latin-font spaces is
      // taller than an Arabic word alone, so the message got shorter when its
      // tokens arrived (#10160). Tests draw every script in one font, so this
      // checks what fixes the height: each text has the same forced strut.
      final struts = <StrutStyle?>{};
      for (final withTokens in [false, true]) {
        await pump(tester, parts, langCode, withTokens: withTokens);
        final texts = tester
            .widgetList<RichText>(
              find.descendant(
                of: find.byType(HtmlMessage),
                matching: find.byType(RichText),
              ),
            )
            .where((t) => t.text.toPlainText(includePlaceholders: false) != '');
        expect(texts, isNotEmpty);
        struts.addAll(texts.map((t) => t.strutStyle));
      }
      expect(struts, hasLength(1));
      expect(struts.single?.forceStrutHeight, isTrue);
    });

    testWidgets('$name with tokens: words keep reading order across lines', (
      tester,
    ) async {
      await pump(tester, parts, langCode, withTokens: true);

      final words = parts.where((p) => p.$2 != null).map((p) => p.$1).toList();
      final rendered = tester
          .widgetList<UnderlineText>(find.byType(UnderlineText))
          .map((w) => w.text)
          .toList();
      expect(rendered, words, reason: 'every token renders, in reading order');

      final boxes = tokenRects(tester);
      final lines = boxes.map((b) => b.top.roundToDouble()).toSet().toList()
        ..sort();
      expect(lines.length, greaterThan(1), reason: 'the message must wrap');

      // The first word opens the first line, at the message's right edge.
      expect(boxes.first.top.roundToDouble(), lines.first);
      expect(boxes.first.right, closeTo(messageRight(tester), 1));

      // Each word sits to the left of the one before it on its line, or
      // opens a lower line — so a full stop follows its word.
      for (var i = 1; i < boxes.length; i++) {
        final prev = boxes[i - 1];
        final cur = boxes[i];
        if (cur.top.roundToDouble() == prev.top.roundToDouble()) {
          expect(
            cur.right,
            lessThanOrEqualTo(prev.left + 0.5),
            reason: '"${words[i]}" must follow "${words[i - 1]}" leftward',
          );
        } else {
          expect(cur.top, greaterThan(prev.top));
        }
      }

      // Every line starts at the message's right edge.
      for (final line in lines) {
        final lineRight = boxes
            .where((b) => b.top.roundToDouble() == line)
            .map((b) => b.right)
            .reduce(max);
        expect(lineRight, closeTo(messageRight(tester), 1));
      }
    });
  }

  for (final (where, html, boldFirst) in [
    ('before', '<strong>لا</strong> المستشفى والمستشفيات', true),
    ('after', 'المستشفى والمستشفيات <strong>لا</strong>', false),
  ]) {
    testWidgets('a bold word $where wrapped plain text is not beside it', (
      tester,
    ) async {
      // Beside a block of two lines, the word would read out of order.
      await pump(
        tester,
        [(html.replaceAll(RegExp('<[^>]+>'), ''), null)],
        'ar',
        withTokens: false,
        html: html,
        // Room for the bold word beside the longest line.
        width: 224,
      );
      Rect rectOf(String text) {
        final p = paragraphOf(tester, text);
        return p.localToGlobal(Offset.zero) & p.size;
      }

      final bold = rectOf('لا');
      final text = rectOf('المستشفى والمستشفيات');
      expect(text.height, greaterThan(bold.height), reason: 'it must wrap');
      if (boldFirst) {
        expect(bold.bottom, lessThanOrEqualTo(text.top + 0.5));
      } else {
        expect(bold.top, greaterThanOrEqualTo(text.bottom - 0.5));
      }
    });
  }

  testWidgets('a message wraps the same in a box a hair narrower than it', (
    tester,
  ) async {
    // The toolbar's copy of a selected message gets the width the chat bubble
    // measured, which comes back a few millionths of a pixel narrower; it
    // must not move a word to a line its box has no room for. A fractional
    // font size gives the words fractional widths, as real fonts do.
    await pump(
      tester,
      _hebrew,
      'he',
      withTokens: true,
      width: null,
      fontSize: 16.3,
    );
    final chat = tester.getSize(find.byType(HtmlMessage));
    final chatLines = tokenRects(tester).map((r) => r.top).toList();
    await pump(
      tester,
      _hebrew,
      'he',
      withTokens: true,
      width: chat.width - 1e-4,
      fontSize: 16.3,
    );
    expect(tokenRects(tester).map((r) => r.top).toList(), chatLines);
  });

  testWidgets('a full stop before a line break stays on its line', (
    tester,
  ) async {
    const parts = [
      ('الف', 'NOUN'),
      (' ', null),
      ('باء', 'NOUN'),
      ('.', 'PUNCT'),
      ('\n\n', null),
      ('جيم', 'NOUN'),
      (' ', null),
      ('دال', 'NOUN'),
      ('.', 'PUNCT'),
    ];
    await pump(tester, parts, 'ar', withTokens: true);
    final boxes = tokenRects(tester);
    // الف باء . | جيم دال .
    expect(boxes[2].top, closeTo(boxes[1].top, 0.5));
    expect(boxes[2].right, lessThanOrEqualTo(boxes[1].left + 0.5));
    expect(boxes[3].top, greaterThan(boxes[2].bottom));
    expect(boxes[3].right, closeTo(boxes[0].right, 1));
  });

  for (final (tag, open, close) in [
    ('list', '<ul><li>', '</li></ul>'),
    ('blockquote', '<blockquote>', '</blockquote>'),
  ]) {
    testWidgets('words in a right-to-left $tag read right-to-left', (
      tester,
    ) async {
      const parts = [('اب', 'NOUN'), (' ', null), ('جد', 'NOUN')];
      await pump(
        tester,
        parts,
        'ar',
        withTokens: true,
        html: '$openاب جد$close',
      );
      final boxes = tokenRects(tester);
      expect(boxes, hasLength(2));
      expect(boxes[0].top, closeTo(boxes[1].top, 0.5));
      expect(boxes[0].left, greaterThan(boxes[1].right - 0.5));
    });
  }

  testWidgets('a line break between paragraphs adds no blank line', (
    tester,
  ) async {
    const parts = [
      ('الف', 'NOUN'),
      (' ', null),
      ('باء', 'NOUN'),
      ('جيم', 'NOUN'),
      (' ', null),
      ('دال', 'NOUN'),
    ];
    Future<double> secondParagraphTop(String html) async {
      await pump(tester, parts, 'ar', withTokens: true, html: html);
      return tokenRects(tester)[2].top;
    }

    expect(
      await secondParagraphTop('<p>الف باء</p>\n<p>جيم دال</p>'),
      closeTo(await secondParagraphTop('<p>الف باء</p><p>جيم دال</p>'), 0.5),
    );
  });

  for (final (name, gap) in [('line', '\n'), ('paragraph', '\n\n')]) {
    testWidgets('a reply with a $name break keeps its height with tokens', (
      tester,
    ) async {
      final parts = [
        ('الف', 'NOUN'),
        (' ', null),
        ('باء', 'NOUN'),
        (gap, null),
        ('جيم', 'NOUN'),
        (' ', null),
        ('دال', 'NOUN'),
      ];
      await pump(tester, parts, 'ar', withTokens: false);
      final plain = tester.getSize(find.byType(HtmlMessage)).height;
      await pump(tester, parts, 'ar', withTokens: true);
      final tokenized = tester.getSize(find.byType(HtmlMessage)).height;
      expect(tokenized, closeTo(plain, 1));
    });
  }

  testWidgets('a number before a line break leaves its line one line tall', (
    tester,
  ) async {
    const parts = [
      ('الف', 'NOUN'),
      (' ', null),
      ('باء', 'NOUN'),
      (' 5\n\n', null),
      ('جيم', 'NOUN'),
    ];
    await pump(tester, parts, 'ar', withTokens: true);
    final boxes = tokenRects(tester);
    final top = tester.getRect(find.byType(HtmlMessage)).top;
    expect(boxes[0].top, closeTo(top, 4));
    expect(boxes[2].top, greaterThan(boxes[0].bottom));
  });

  testWidgets('a <br> in a right-to-left message starts a new line', (
    tester,
  ) async {
    const parts = [('اب', 'NOUN'), ('\n', null), ('جد', 'NOUN')];
    await pump(tester, parts, 'ar', withTokens: true, html: 'اب<br>جد');
    final boxes = tokenRects(tester);
    expect(boxes, hasLength(2));
    expect(boxes[1].top, greaterThan(boxes[0].bottom - 0.5));
  });

  for (final (name, formatted) in [
    ('list', '<p>اب</p>\n<ul>\n<li>جد</li>\n<li>هو</li>\n</ul>\n<p>زي</p>'),
    (
      'quote',
      '<p>اب</p>\n<blockquote>\n<p>جد هو</p>\n</blockquote>\n<p>زي</p>',
    ),
  ]) {
    testWidgets('a markdown $name adds no blank lines around it', (
      tester,
    ) async {
      const parts = [
        ('اب', 'NOUN'),
        (' ', null),
        ('جد', 'NOUN'),
        (' ', null),
        ('هو', 'PRON'),
        (' ', null),
        ('زي', 'NOUN'),
      ];
      Future<double> height(String html) async {
        await pump(tester, parts, 'ar', withTokens: true, html: html);
        return tester.getSize(find.byType(HtmlMessage)).height;
      }

      expect(
        await height(formatted),
        closeTo(await height(formatted.replaceAll('\n', '')), 1),
      );
    });
  }

  testWidgets('a line break after a word puts a list on its own line', (
    tester,
  ) async {
    const parts = [('اب', 'NOUN'), ('\n', null), ('جد', 'NOUN')];
    await pump(
      tester,
      parts,
      'ar',
      withTokens: true,
      html: 'اب\n<ul><li>جد</li></ul>',
    );
    final boxes = tokenRects(tester);
    expect(boxes[1].top, greaterThan(boxes[0].bottom - 0.5));
  });

  testWidgets('a line break after a <br> adds no blank line', (tester) async {
    const parts = [('اب', 'NOUN'), ('\n', null), ('جد', 'NOUN')];
    Future<double> height(String html) async {
      await pump(tester, parts, 'ar', withTokens: true, html: html);
      return tester.getSize(find.byType(HtmlMessage)).height;
    }

    expect(await height('اب<br />\nجد'), closeTo(await height('اب<br>جد'), 1));
  });

  testWidgets('a number between words takes one space on each side', (
    tester,
  ) async {
    // Two words around a number, so it wraps as the plain text did.
    const parts = [('اب', 'NOUN'), (' 3 ', null), ('جد', 'NOUN')];
    await pump(tester, parts, 'ar', withTokens: true);
    final boxes = tokenRects(tester);
    expect(boxes[0].top, closeTo(boxes[1].top, 0.5));
    // The test font draws every glyph, a space included, as a square.
    const glyph = 16.0;
    expect(boxes[0].left - boxes[1].right, closeTo(3 * glyph, 1));
  });

  testWidgets('a right-to-left message keeps its divider and image text', (
    tester,
  ) async {
    const parts = [('اب', 'NOUN'), (' ', null), ('جد', 'NOUN')];
    await pump(
      tester,
      parts,
      'ar',
      withTokens: true,
      html:
          '<p>اب <img src="https://example.com/a.png" alt="ALT"></p>'
          '<hr><p>جد</p>',
    );
    expect(find.byType(Divider), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains('ALT'),
      ),
      findsWidgets,
    );
  });

  testWidgets('code in a right-to-left message reads left-to-right', (
    tester,
  ) async {
    const parts = [('اب', 'NOUN'), (' ', null), ('f(x);', null)];
    await pump(
      tester,
      parts,
      'ar',
      withTokens: true,
      html: 'اب <code>f(x);</code>',
    );
    expect(paragraphOf(tester, 'f(x);').textDirection, TextDirection.ltr);
  });

  testWidgets('a left-to-right message stays left-to-right', (tester) async {
    await pump(
      tester,
      const [('hola', 'INTJ'), (' ', null), ('mundo', 'NOUN')],
      'es',
      withTokens: true,
    );
    final boxes = tokenRects(tester);
    expect(boxes[0].left, lessThan(boxes[1].left));
    expect(
      boxes[0].left,
      closeTo(tester.getRect(find.byType(HtmlMessage)).left, 1),
    );
  });

  group('target-vocab highlight (#10094)', () {
    // "and a window, and a sofa": the conjunction is a token of its own,
    // written joined to the noun.
    const arabicAnd = [
      ('غرفة', 'NOUN'),
      (' ', null),
      ('و', 'CCONJ'),
      ('نافذة', 'NOUN'),
      (' ', null),
      ('و', 'CCONJ'),
      ('أريكة', 'NOUN'),
      ('.', 'PUNCT'),
    ];
    const spanish = [
      ('Hoy', 'ADV'),
      (' ', null),
      ('hace', 'VERB'),
      (' ', null),
      ('sol', 'NOUN'),
      (',', 'PUNCT'),
      (' ', null),
      ('amigo', 'NOUN'),
      ('.', 'PUNCT'),
    ];

    testWidgets('a highlighted noun stays joined to the "و" before it', (
      tester,
    ) async {
      await pump(
        tester,
        arabicAnd,
        'ar',
        withTokens: true,
        vocabLemmas: {'نافذة', 'أريكة'},
      );
      expect(find.byType(HighlightBox), findsNWidgets(2));
      final boxes = tokenRects(tester);
      // غرفة | و نافذة | و أريكة .
      expect(boxes[2].right, closeTo(boxes[1].left, 0.01));
      expect(boxes[4].right, closeTo(boxes[3].left, 0.01));
      expect(boxes[5].right, closeTo(boxes[4].left, 0.01));
    });

    for (final (name, parts, langCode, vocab) in [
      ('Arabic', arabicAnd, 'ar', {'نافذة', 'أريكة'}),
      ('Spanish', spanish, 'es', {'hace sol', 'amigo'}),
    ]) {
      testWidgets('$name words keep their places when highlighted', (
        tester,
      ) async {
        // The bot's plain text, before its tokens arrive.
        await pump(tester, parts, langCode, withTokens: false, width: null);
        final plain = tester.getSize(find.byType(HtmlMessage));

        await pump(tester, parts, langCode, withTokens: true, width: null);
        expect(find.byType(HighlightBox), findsNothing);
        final size = tester.getSize(find.byType(HtmlMessage));
        expect(size.height, closeTo(plain.height, 1));
        expect(size.width, closeTo(plain.width, 1));
        final boxes = tokenRects(tester);
        expect(
          boxes.map((b) => b.top).toSet().length,
          greaterThan(1),
          reason: 'the message must wrap',
        );

        await pump(
          tester,
          parts,
          langCode,
          withTokens: true,
          width: null,
          vocabLemmas: vocab,
        );
        expect(find.byType(HighlightBox), findsWidgets);
        expect(tester.getSize(find.byType(HtmlMessage)), size);
        expect(tokenRects(tester), boxes);
      });
    }
  });
}
