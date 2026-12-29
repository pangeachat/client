import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'get_test_client.dart';

/// A related representation the display path cannot read is treated as absent
/// and reported once per session per reason, so a broken writer or parser is
/// visible instead of silently hiding tokens and transcripts.
void main() {
  const messageEventId = r'$msg:fakeServer.notExisting';
  const prefix = PangeaMessageEvent.malformedRepresentationKeyPrefix;

  late Client client;
  late Room room;
  late Timeline timeline;

  setUp(() async {
    client = await getTestClient();
    room = Room(id: '!chat:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
    ErrorHandler.resetReportedOnceKeysForTest();
  });

  tearDown(() async {
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  Event message({required String msgtype}) => Event(
    type: EventTypes.Message,
    eventId: messageEventId,
    senderId: '@othertest:fakeServer.notExisting',
    originServerTs: DateTime.now(),
    content: {
      'msgtype': msgtype,
      'body': 'hola',
      MessageConstants.tokensSent: PangeaMessageTokens(
        tokens: [
          PangeaToken.fromJson({
            'text': {'content': 'hola', 'offset': 0, 'length': 4},
            'lemma': {'text': 'hola', 'save_vocab': true, 'form': 'hola'},
            'pos': 'INTJ',
            'morph': <String, dynamic>{},
          }),
        ],
        detections: const [
          LanguageDetectionModel(langCode: 'es', confidence: 1),
        ],
      ).toJson(),
    },
    room: room,
  );

  void relate(Event related) {
    timeline.aggregatedEvents[messageEventId] = {
      PangeaEventTypes.representation: {related},
    };
  }

  // A representation event whose payload has the wrong type for a field.
  // (Not an empty payload: that path calls `debugger()`, which pauses the
  // test isolate.)
  Event unreadableRepresentation() => Event(
    type: PangeaEventTypes.representation,
    eventId: r'$bad:fakeServer.notExisting',
    senderId: client.userID!,
    originServerTs: DateTime.now(),
    content: const {
      PangeaEventTypes.representation: {'lang': 5, 'txt': 'x'},
    },
    room: room,
  );

  PangeaMessageEvent wrap(Event event) =>
      PangeaMessageEvent(event: event, timeline: timeline, ownMessage: false);

  test('a wrong-type event under the relation is skipped and reported', () {
    relate(
      Event(
        type: EventTypes.Message,
        eventId: r'$wrong:fakeServer.notExisting',
        senderId: client.userID!,
        originServerTs: DateTime.now(),
        content: const {'msgtype': 'm.text', 'body': 'x'},
        room: room,
      ),
    );

    final reps = wrap(message(msgtype: MessageTypes.Text)).representations;

    expect(reps.where((r) => r.event != null), isEmpty);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('${prefix}wrong_relation_type'),
    );
  });

  test('an unreadable correction falls back to the original and is '
      'reported', () {
    relate(unreadableRepresentation());

    final sent = wrap(message(msgtype: MessageTypes.Text)).correctedSent;

    expect(sent?.content.originalSent, isTrue);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('${prefix}unreadable_content'),
    );
  });

  test('the reported error never quotes the parse error', () {
    const learnerText = 'mi secreto';
    try {
      throw const FormatException('Unexpected character', learnerText);
    } on FormatException catch (parseError) {
      expect(parseError.toString(), contains(learnerText));
      final reported = PangeaMessageEvent.malformedRepresentationError(
        'unreadable_correction',
      );
      expect(reported.toString(), isNot(contains(learnerText)));
      expect(reported.toString(), contains('unreadable_correction'));
    }
  });

  test('an unreadable STT representation is absent and reported', () {
    relate(unreadableRepresentation());

    final stt = wrap(
      message(msgtype: MessageTypes.Audio),
    ).getSpeechToTextLocal();

    expect(stt, isNull);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('${prefix}unreadable_content'),
    );
  });
}
