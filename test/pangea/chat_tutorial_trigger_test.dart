import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/tutorials/chat_tutorial_trigger.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #10012: the chat tutorial starts on the newest message the chat shows when
/// it is in the learner's target language and has a word new to them. The
/// events that arrive after a message do not hide it, so a bot reply whose
/// tokens arrive a moment later starts the tutorial when they do.

const _botId = '@bot:fakeServer.notExisting';
const _replyId = r'$reply:fakeServer.notExisting';
const _text = 'El gato duerme';

final _tokens = [
  _token('El', 0, 'DET'),
  _token('gato', 3, 'NOUN'),
  _token('duerme', 8, 'VERB'),
];

PangeaToken _token(String content, int offset, String partOfSpeech) =>
    PangeaToken.fromJson({
      'text': {'content': content, 'offset': offset, 'length': content.length},
      'lemma': {'text': content, 'save_vocab': true, 'form': content},
      'morph': {'Pos': partOfSpeech},
    });

Map<String, dynamic> _wireTokens(
  List<PangeaToken> tokens, {
  String langCode = 'es',
}) => {
  'tkns': tokens.map((token) => token.toJson()).toList(),
  'detections': [
    {'lang_code': langCode, 'confidence': '1.0000'},
  ],
};

void main() {
  late Client client;
  late Room room;
  late Timeline timeline;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    MatrixState.pangeaController = _NewLearner();
  });

  setUp(() async {
    TokensUtil.instance.clearNewTokenCache();
    client = await getTestClient();
    room = Room(id: '!chat:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
  });

  tearDown(() async {
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  Future<void> arrive(Event event) async {
    client.onTimelineEvent.add(event);
    await Future<void>.delayed(Duration.zero);
  }

  ChatTutorialTrigger? trigger({bool isWritingMessage = false}) =>
      ChatTutorialTrigger.find(
        timeline,
        targetLanguage: 'es',
        userId: client.userID,
        isWritingMessage: isWritingMessage,
      );

  Event reply({List<PangeaToken> embedded = const []}) => Event(
    type: EventTypes.Message,
    eventId: _replyId,
    senderId: _botId,
    originServerTs: DateTime(2026, 12, 9, 12),
    content: {
      'msgtype': MessageTypes.Text,
      'body': _text,
      MessageConstants.tokensSent: _wireTokens(embedded),
    },
    room: room,
  );

  Event record(
    String eventId, {
    required String type,
    required String relationType,
    required Map<String, dynamic> content,
    String relatesTo = _replyId,
  }) => Event(
    type: type,
    eventId: eventId,
    senderId: _botId,
    originServerTs: DateTime(2026, 12, 9, 12, 0, 2),
    content: {
      'm.relates_to': {'rel_type': relationType, 'event_id': relatesTo},
      ...content,
    },
    room: room,
  );

  Event lateTokens() => record(
    r'$late:fakeServer.notExisting',
    type: PangeaEventTypes.representation,
    relationType: PangeaEventTypes.representation,
    content: {
      PangeaEventTypes.representation: {
        'lang': 'es',
        'txt': _text,
        'snt': true,
        'tkns': _wireTokens(_tokens),
      },
    },
  );

  test('waits while the learner is writing a message', () async {
    await arrive(reply(embedded: _tokens));

    expect(trigger(isWritingMessage: true), isNull);
    expect(trigger()?.event.eventId, _replyId);
  });

  test('starts on a reply that carries its tokens', () async {
    await arrive(reply(embedded: _tokens));

    final found = trigger();
    expect(found?.event.eventId, _replyId);
    expect(found?.token.text.content, 'gato');
  });

  test('starts on a reply when its late tokens arrive', () async {
    await arrive(reply());
    expect(trigger(), isNull);

    await arrive(lateTokens());
    expect(timeline.events.first.type, PangeaEventTypes.representation);

    final found = trigger();
    expect(found?.event.eventId, _replyId);
    expect(found?.token.text.content, 'gato');
  });

  group('an event that arrives after the reply does not hide it', () {
    final records = <String, Event Function()>{
      'a member joining': () => Event(
        type: EventTypes.RoomMember,
        eventId: r'$join:fakeServer.notExisting',
        senderId: '@other:fakeServer.notExisting',
        stateKey: '@other:fakeServer.notExisting',
        originServerTs: DateTime(2026, 12, 9, 12, 0, 2),
        content: {'membership': 'join'},
        room: room,
      ),
      'a translation of it': () => record(
        r'$translation:fakeServer.notExisting',
        type: PangeaEventTypes.representation,
        relationType: PangeaEventTypes.representation,
        content: {
          PangeaEventTypes.representation: {
            'lang': 'en',
            'txt': 'The cat sleeps',
          },
        },
      ),
      'tokens for a representation of it': () => record(
        r'$tokens:fakeServer.notExisting',
        type: PangeaEventTypes.tokens,
        relationType: PangeaEventTypes.tokens,
        relatesTo: r'$translation:fakeServer.notExisting',
        content: {PangeaEventTypes.tokens: _wireTokens(_tokens)},
      ),
      'a reaction to it': () => record(
        r'$reaction:fakeServer.notExisting',
        type: EventTypes.Reaction,
        relationType: RelationshipTypes.reaction,
        content: {},
      ),
      'a read-aloud recording of it': () => record(
        r'$recording:fakeServer.notExisting',
        type: EventTypes.Message,
        relationType: PangeaEventTypes.textToSpeech,
        content: {
          'msgtype': MessageTypes.Audio,
          'body': 'audio.mp3',
          MessageConstants.transcription: <String, dynamic>{},
        },
      ),
      'an edit': () => record(
        r'$edit:fakeServer.notExisting',
        type: EventTypes.Message,
        relationType: RelationshipTypes.edit,
        content: {
          'msgtype': MessageTypes.Text,
          'body': '* $_text',
          'm.new_content': {
            'msgtype': MessageTypes.Text,
            'body': _text,
            MessageConstants.tokensSent: _wireTokens(_tokens),
          },
        },
      ),
    };

    for (final entry in records.entries) {
      test(entry.key, () async {
        await arrive(reply(embedded: _tokens));
        await arrive(entry.value());
        expect(timeline.events.first.eventId, isNot(_replyId));

        expect(trigger()?.event.eventId, _replyId);
      });
    }
  });

  test('a newer message that does not qualify keeps the reply from '
      'starting it', () async {
    await arrive(reply(embedded: _tokens));
    await arrive(
      Event(
        type: EventTypes.Message,
        eventId: r'$english:fakeServer.notExisting',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 12, 9, 12, 1),
        content: {
          'msgtype': MessageTypes.Text,
          'body': 'The cat sleeps',
          MessageConstants.tokensSent: _wireTokens([
            _token('cat', 4, 'NOUN'),
          ], langCode: 'en'),
        },
        room: room,
      ),
    );

    expect(trigger(), isNull);
  });
}

/// A learner of Spanish whose analytics have loaded and who has used no words
/// yet, so every content word is new to them.
class _NewLearner implements PangeaController {
  final FakePangeaController _base = FakePangeaController(
    userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
  );

  @override
  UserController get userController => _base.userController;

  @override
  SubscriptionController get subscriptionController =>
      _base.subscriptionController;

  @override
  final MatrixState matrixState = _LoadedMatrixState();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _LoadedMatrixState implements MatrixState {
  @override
  final AnalyticsDataService analyticsDataService = _NoWordsUsed();

  // `State` mixes in Diagnosticable, whose toString takes a named argument
  // that `Object.toString` lacks, the one member noSuchMethod can't cover.
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_LoadedMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoWordsUsed implements AnalyticsDataService {
  @override
  bool get isInitializing => false;

  @override
  bool hasUsedConstruct(ConstructIdentifier id) => false;

  @override
  bool isConstructBlocked(ConstructIdentifier id) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
