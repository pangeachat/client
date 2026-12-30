import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event_cache.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #10012: the bot sends a reply with an empty token list, then posts the
/// reply's tokens a moment later in a sent-text representation of it
/// (pangea-bot#1610). The reply reads those tokens wherever it reads its own,
/// and ignores any representation that does not match it exactly.

const _botId = '@bot:fakeServer.notExisting';
const _replyId = r'$reply:fakeServer.notExisting';
const _text = 'El gato duerme';

final _tokens = [_token('El', 0), _token('gato', 3), _token('duerme', 8)];

PangeaToken _token(String content, int offset) => PangeaToken.fromJson({
  'text': {'content': content, 'offset': offset, 'length': content.length},
  'lemma': {'text': content, 'save_vocab': true, 'form': content},
  'morph': {'Pos': 'NOUN'},
});

/// Tokens as the bot writes them: lists, and a confidence that is a string.
Map<String, dynamic> _wireTokens(
  List<PangeaToken> tokens, {
  String langCode = 'es',
}) => {
  'tkns': tokens.map((token) => token.toJson()).toList(),
  'detections': [
    {'lang_code': langCode, 'confidence': '1.0000'},
  ],
};

List<String>? _texts(List<PangeaToken>? tokens) =>
    tokens?.map((token) => token.text.content).toList();

void main() {
  late Client client;
  late Room room;
  late Timeline timeline;

  setUpAll(() {
    MatrixState.pangeaController = FakePangeaController(
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
  });

  setUp(() async {
    client = await getTestClient();
    room = Room(id: '!chat:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
  });

  tearDown(() async {
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  Event reply({
    List<PangeaToken> embedded = const [],
    bool namesLanguage = true,
  }) => Event(
    type: EventTypes.Message,
    eventId: _replyId,
    senderId: _botId,
    originServerTs: DateTime(2026, 12, 9, 12),
    content: {
      'msgtype': MessageTypes.Text,
      'body': _text,
      MessageConstants.tokensSent: namesLanguage
          ? _wireTokens(embedded)
          : {'tkns': embedded.map((token) => token.toJson()).toList()},
    },
    room: room,
  );

  PangeaMessageEvent message({List<PangeaToken> embedded = const []}) =>
      PangeaMessageEvent(
        event: reply(embedded: embedded),
        timeline: timeline,
        ownMessage: false,
      );

  Event representation({
    String eventId = r'$late:fakeServer.notExisting',
    String senderId = _botId,
    String langCode = 'es',
    String text = _text,
    bool sent = true,
    bool correction = false,
    List<PangeaToken>? tokens,
    bool embedTokens = true,
    DateTime? sentAt,
    String relatesTo = _replyId,
  }) => Event(
    type: PangeaEventTypes.representation,
    eventId: eventId,
    senderId: senderId,
    originServerTs: sentAt ?? DateTime(2026, 12, 9, 12, 0, 2),
    content: {
      'm.relates_to': {
        'rel_type': PangeaEventTypes.representation,
        'event_id': relatesTo,
      },
      PangeaEventTypes.representation: {
        'lang': langCode,
        'txt': text,
        if (sent) 'snt': true,
        if (correction) 'crctn': true,
        if (embedTokens)
          'tkns': _wireTokens(tokens ?? _tokens, langCode: langCode),
      },
    },
    room: room,
  );

  group('a reply sent with an empty token list', () {
    test('reads as its language before its tokens arrive', () {
      final pending = message();

      expect(pending.correctedSent?.langCode, 'es');
      expect(pending.messageDisplayRepresentation?.tokens, isEmpty);
      expect(pending.sentTokens, isEmpty);
    });

    test('reads the tokens of its late sent-text representation', () {
      timeline.addAggregatedEvent(representation());
      final arrived = message();

      expect(_texts(arrived.originalSent?.tokens), ['El', 'gato', 'duerme']);
      expect(_texts(arrived.sentTokens), ['El', 'gato', 'duerme']);
      expect(arrived.correctedSent, same(arrived.originalSent));
      expect(arrived.messageDisplayRepresentation, same(arrived.originalSent));
      // Still the reply's own entry: its language and text, with no event.
      expect(arrived.originalSent?.event, isNull);
      expect(arrived.originalSent?.langCode, 'es');
      expect(arrived.originalSent?.text, _text);
    });

    test('a cached reply picks the tokens up when they arrive', () {
      final cache = PangeaMessageEventCache();
      final event = reply();
      final before = cache.get(event, timeline, ownMessage: false);
      expect(before.messageDisplayRepresentation?.tokens, isEmpty);

      timeline.addAggregatedEvent(representation());
      final after = cache.get(event, timeline, ownMessage: false);

      expect(after, same(before));
      expect(_texts(after.messageDisplayRepresentation?.tokens), [
        'El',
        'gato',
        'duerme',
      ]);
    });

    test('the newest matching representation supplies the tokens', () {
      timeline.addAggregatedEvent(
        representation(
          eventId: r'$older:fakeServer.notExisting',
          tokens: [_token('El', 0)],
          sentAt: DateTime(2026, 12, 9, 12, 0, 1),
        ),
      );
      timeline.addAggregatedEvent(representation());

      expect(_texts(message().sentTokens), ['El', 'gato', 'duerme']);
    });

    test('a newer representation with no tokens is passed over', () {
      timeline.addAggregatedEvent(representation());
      timeline.addAggregatedEvent(
        representation(
          eventId: r'$empty:fakeServer.notExisting',
          tokens: const [],
          sentAt: DateTime(2026, 12, 9, 12, 0, 3),
        ),
      );

      expect(_texts(message().sentTokens), ['El', 'gato', 'duerme']);
    });

    test('a malformed representation is passed over', () {
      timeline.addAggregatedEvent(representation());
      timeline.addAggregatedEvent(
        Event(
          type: PangeaEventTypes.representation,
          eventId: r'$malformed:fakeServer.notExisting',
          senderId: _botId,
          originServerTs: DateTime(2026, 12, 9, 12, 0, 3),
          content: {
            'm.relates_to': {
              'rel_type': PangeaEventTypes.representation,
              'event_id': _replyId,
            },
            PangeaEventTypes.representation: {'lang': 'es', 'snt': true},
          },
          room: room,
        ),
      );

      expect(_texts(message().sentTokens), ['El', 'gato', 'duerme']);
    });
  });

  group('a reply the bot sent as an edit', () {
    const editId = r'$edit:fakeServer.notExisting';
    const editedText = 'El perro duerme';
    final editedTokens = [
      _token('El', 0),
      _token('perro', 3),
      _token('duerme', 9),
    ];

    Event edit() => Event(
      type: EventTypes.Message,
      eventId: editId,
      senderId: _botId,
      originServerTs: DateTime(2026, 12, 9, 12, 0, 1),
      content: {
        'msgtype': MessageTypes.Text,
        'body': '* $editedText',
        'm.new_content': {
          'msgtype': MessageTypes.Text,
          'body': editedText,
          MessageConstants.tokensSent: _wireTokens(const []),
        },
        'm.relates_to': {
          'rel_type': RelationshipTypes.edit,
          'event_id': _replyId,
        },
      },
      room: room,
    );

    Event lateTokensForEdit() => representation(
      text: editedText,
      tokens: editedTokens,
      relatesTo: editId,
    );

    test('reads the late tokens posted for the edit', () {
      timeline.addAggregatedEvent(edit());
      timeline.addAggregatedEvent(lateTokensForEdit());

      expect(_texts(message().sentTokens), ['El', 'perro', 'duerme']);
    });

    test('a cached reply picks them up when they arrive', () {
      final cache = PangeaMessageEventCache();
      final event = reply();
      timeline.addAggregatedEvent(edit());
      final before = cache.get(event, timeline, ownMessage: false);
      expect(before.messageDisplayRepresentation?.tokens, isEmpty);

      timeline.addAggregatedEvent(lateTokensForEdit());
      final after = cache.get(event, timeline, ownMessage: false);

      expect(after, same(before));
      expect(_texts(after.messageDisplayRepresentation?.tokens), [
        'El',
        'perro',
        'duerme',
      ]);
    });
  });

  group('a representation that does not match the reply is ignored', () {
    final mismatches = <String, Event Function()>{
      'from someone else': () =>
          representation(senderId: '@other:fakeServer.notExisting'),
      'not the sent text': () => representation(sent: false),
      'a correction': () => representation(correction: true),
      'in another language': () => representation(langCode: 'pt'),
      'for other text': () => representation(text: 'El perro duerme'),
      'with no tokens': () => representation(tokens: const []),
    };

    for (final mismatch in mismatches.entries) {
      test(mismatch.key, () {
        timeline.addAggregatedEvent(mismatch.value());

        expect(message().originalSent?.tokens, isEmpty);
      });
    }

    // The chat redraws a message when a representation of it arrives, and not
    // when a tokens event under that representation does.
    test('with its tokens in a separate event under it', () {
      final unembedded = representation(embedTokens: false);
      timeline.addAggregatedEvent(unembedded);
      timeline.addAggregatedEvent(
        Event(
          type: PangeaEventTypes.tokens,
          eventId: r'$tokens:fakeServer.notExisting',
          senderId: _botId,
          originServerTs: DateTime(2026, 12, 9, 12, 0, 3),
          content: {
            'm.relates_to': {
              'rel_type': PangeaEventTypes.tokens,
              'event_id': unembedded.eventId,
            },
            PangeaEventTypes.tokens: _wireTokens(_tokens),
          },
          room: room,
        ),
      );

      expect(message().originalSent?.tokens, isEmpty);
    });

    test('when the reply names no language', () {
      timeline.addAggregatedEvent(representation());
      final unnamed = PangeaMessageEvent(
        event: reply(namesLanguage: false),
        timeline: timeline,
        ownMessage: false,
      );

      expect(unnamed.originalSent?.tokens, isEmpty);
    });
  });

  group('unchanged', () {
    test('a reply that embeds its tokens keeps them', () {
      timeline.addAggregatedEvent(representation());

      expect(_texts(message(embedded: [_token('gato', 3)]).sentTokens), [
        'gato',
      ]);
    });

    test('a token correction still wins for display, and the late tokens '
        'stay the sent ones', () {
      timeline.addAggregatedEvent(representation());
      final correction = PangeaMessageEvent.buildTokenCorrection(
        fullText: _text,
        tokensSent: PangeaMessageTokens(
          tokens: [_token('El gato', 0), _token('duerme', 8)],
          detections: const [
            LanguageDetectionModel(langCode: 'es', confidence: 1),
          ],
        ),
      );
      timeline.addAggregatedEvent(
        Event(
          type: PangeaEventTypes.representation,
          eventId: r'$correction:fakeServer.notExisting',
          senderId: client.userID!,
          originServerTs: DateTime(2026, 12, 9, 12, 1),
          content: {
            'm.relates_to': {
              'rel_type': PangeaEventTypes.representation,
              'event_id': _replyId,
            },
            PangeaEventTypes.representation: correction.toJson(),
          },
          room: room,
        ),
      );
      final corrected = message();

      expect(_texts(corrected.messageDisplayRepresentation?.tokens), [
        'El gato',
        'duerme',
      ]);
      expect(_texts(corrected.sentTokens), ['El', 'gato', 'duerme']);
    });
  });
}
