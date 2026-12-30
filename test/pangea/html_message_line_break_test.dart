import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/html_message.dart';
import 'package:fluffychat/routes/chat/html_message_parse_cache.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_message_toolbar_host.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// A left-to-right message counts each line break once, so it keeps its
/// height and its lines when its tokens arrive (#10097).

/// One line of 16 px message text.
const double _line = 21;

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
    room = Room(id: '!breaks:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
  });

  tearDown(() async {
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  /// A token for each word, number, emoji and full stop of [html]'s text, as
  /// the choreographer sends them.
  ///
  /// With [breakTokens] each line break has one too, as in messages from
  /// before May 2026.
  List<PangeaToken> tokensOf(String html, {required bool breakTokens}) {
    final body = html.replaceAll(RegExp('<[^>]+>'), '');
    return [
      for (final m in RegExp(
        breakTokens ? r'\p{L}+|\d+|\.|😀|\n' : r'\p{L}+|\d+|\.|😀',
        unicode: true,
      ).allMatches(body))
        PangeaToken.fromJson({
          'text': {
            'content': m[0],
            'offset': body.substring(0, m.start).characters.length,
            'length': m[0]!.characters.length,
          },
          'lemma': {'text': m[0], 'save_vocab': true, 'form': m[0]},
          'morph': {
            'pos': m[0] == '\n'
                ? 'SPACE'
                : m[0] == '.'
                ? 'PUNCT'
                : RegExp(r'\p{L}', unicode: true).hasMatch(m[0]!)
                ? 'NOUN'
                : 'SYM',
          },
        }),
    ];
  }

  /// Draws [html] and returns its height and, for each of [words], the number
  /// of the line it is on.
  Future<(double, List<int>)> layOut(
    WidgetTester tester,
    String html,
    List<String> words, {
    required bool withTokens,
    bool isPracticeMode = false,
    bool breakTokens = false,
  }) async {
    final message = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId:
            '\$breaks-$withTokens-$breakTokens-${html.hashCode}:fakeServer.notExisting',
        senderId: '@bot:fakeServer.notExisting',
        originServerTs: DateTime.now(),
        content: {
          'msgtype': 'm.text',
          'body': html,
          MessageConstants.tokensSent: PangeaMessageTokens(
            tokens: withTokens
                ? tokensOf(html, breakTokens: breakTokens)
                : const [],
            detections: [LanguageDetectionModel(langCode: 'es', confidence: 1)],
          ).toJson(),
        },
        room: room,
      ),
      timeline: timeline,
      ownMessage: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: HtmlMessage(
              html: html,
              room: room,
              fontSize: 16,
              linkStyle: const TextStyle(),
              onOpen: (_) {},
              event: message.event,
              pangeaMessageEvent: message,
              controller: FakeMessageToolbarHost(room),
              isPracticeMode: isPracticeMode,
            ),
          ),
        ),
      ),
    );

    final box = tester.getRect(find.byType(HtmlMessage));
    double centerOf(String word) {
      for (final p in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        final start = p.text.toPlainText().indexOf(word);
        if (start == -1) continue;
        final rect = p
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .first
            .toRect();
        return p.localToGlobal(rect.center).dy - box.top;
      }
      fail('"$word" is not drawn');
    }

    return (box.height, [for (final w in words) centerOf(w) ~/ _line]);
  }

  for (final (name, html, words, lines) in [
    ('a word', '<p>Hola amigo.\nVamos hoy.</p>', ['Hola', 'Vamos'], [0, 1]),
    ('a number', '<p>Hola amigo.\n3 gatos.</p>', ['amigo', '3'], [0, 1]),
    ('an emoji', '<p>Hola amigo.\n😀 gatos.</p>', ['amigo', 'gatos'], [0, 1]),
    ('a number, after one', '<p>Son 5\n3 gatos.</p>', ['5', '3'], [0, 1]),
    (
      'a word, after an emoji',
      '<p>Hola 😀\nVamos.</p>',
      ['Hola', 'Vamos'],
      [0, 1],
    ),
    (
      'a word, after bold',
      '<p><b>Hola</b>\nVamos.</p>',
      ['Hola', 'Vamos'],
      [0, 1],
    ),
    (
      'a word, after <br>',
      '<p>Hola.<br>\nVamos.</p>',
      ['Hola', 'Vamos'],
      [0, 1],
    ),
    (
      'a number, after <br>',
      '<p>Hola.<br />\n3 gatos.</p>',
      ['Hola', '3'],
      [0, 1],
    ),
    (
      'a word, <br> alone',
      '<p>Hola.<br/>Vamos.</p>',
      ['Hola', 'Vamos'],
      [0, 1],
    ),
    (
      'a word, blank line',
      'Hola amigo.\n\nVamos hoy.',
      ['Hola', 'Vamos'],
      [0, 2],
    ),
    ('a number, blank line', 'Hola amigo.\n\n3 gatos.', ['Hola', '3'], [0, 2]),
    (
      'three lines',
      'Hola.\n3 gatos.\nVamos.',
      ['Hola', '3', 'Vamos'],
      [0, 1, 2],
    ),
  ]) {
    for (final withTokens in [false, true]) {
      for (final practice in [false, true]) {
        testWidgets('a break before $name counts once '
            '(tokens: $withTokens, practice: $practice)', (tester) async {
          final (height, drawn) = await layOut(
            tester,
            html,
            words,
            withTokens: withTokens,
            isPracticeMode: practice,
          );
          if (!practice) expect(height, closeTo((lines.last + 1) * _line, 1));
          expect(drawn, lines);
        });
      }
    }
  }

  for (final (html, line) in [
    ('<p>Hola amigo.\nVamos hoy.</p>', 1),
    ('<p>Hola amigo.\n\nVamos hoy.</p>', 2),
  ]) {
    testWidgets('a break that is a token itself is drawn ($line)', (
      tester,
    ) async {
      final (height, drawn) = await layOut(
        tester,
        html,
        ['Hola', 'Vamos'],
        withTokens: true,
        breakTokens: true,
      );
      expect(height, closeTo((line + 1) * _line, 1));
      expect(drawn, [0, line]);
    });
  }

  testWidgets('a message without tokens stays one paragraph', (tester) async {
    // Split up, its links would be read out of order by a screen reader.
    const body = 'Mira esto.\nHola gatos.';
    await layOut(tester, body, [], withTokens: false);
    expect(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == body,
      ),
      findsOneWidget,
    );
  });

  for (final (name, html, height) in [
    ('two paragraphs', '<p>Hola amigo.</p><p>Vamos hoy.</p>', 58.0),
    (
      'two paragraphs on two lines',
      '<p>Hola amigo.</p>\n<p>Vamos hoy.</p>',
      58.0,
    ),
    (
      'a list between paragraphs',
      '<p>Hola.</p>\n<ul>\n<li>uno</li>\n<li>dos</li>\n</ul>\n<p>Vamos.</p>',
      null,
    ),
  ]) {
    testWidgets('$name keep their height when the tokens arrive', (
      tester,
    ) async {
      final (plain, _) = await layOut(tester, html, [], withTokens: false);
      final (tokenized, _) = await layOut(tester, html, [], withTokens: true);
      expect(tokenized, closeTo(plain, 1));
      if (height != null) expect(plain, closeTo(height, 1));
    });
  }
}
