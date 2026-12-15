import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_target_generator.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';

const _roomId = '!practice:example.com';

/// A sent message whose learner typed "yo hablas" and accepted "hablo". It
/// carries its own English text, so the exercise hint needs no request.
MatrixEvent _correctedMessage(String eventId) {
  const typed = 'yo hablas';
  const sent = 'yo hablo';
  final choreo =
      ChoreoRecordModel(choreoSteps: [], openMatches: [], originalText: typed)
        ..addRecord(
          sent,
          match: PangeaMatch(
            status: PangeaMatchStatusEnum.accepted,
            match: SpanData(
              message: null,
              shortMessage: null,
              choices: [
                SpanChoice(
                  value: 'hablo',
                  type: SpanChoiceTypeEnum.suggestion,
                  selected: true,
                  timestamp: DateTime.utc(2026, 1, 2),
                ),
              ],
              offset: 3,
              length: 5,
              fullText: typed,
              type: ReplacementTypeEnum.verbConjugation,
              rule: null,
            ),
          ),
        );
  return MatrixEvent(
    eventId: eventId,
    type: EventTypes.Message,
    senderId: '@test:fakeServer.notExisting',
    originServerTs: DateTime.utc(2026, 1, 2),
    content: {
      'msgtype': MessageTypes.Text,
      'body': sent,
      MessageConstants.choreoRecord: choreo.toJson(),
      MessageConstants.tokensSent: PangeaMessageTokens(
        detections: [LanguageDetectionModel(langCode: 'es', confidence: 1)],
        tokens: [
          PangeaToken(
            text: PangeaTokenText.fromJson({'content': 'hablo', 'offset': 3}),
            lemma: Lemma(text: 'hablar', saveVocab: true, form: 'hablo'),
            pos: 'VERB',
            morph: const {},
          ),
        ],
      ).toJson(),
      MessageConstants.originalWritten: PangeaRepresentation(
        langCode: 'en',
        text: 'I speak',
        originalSent: false,
        originalWritten: true,
      ).toJson(),
    },
  );
}

/// A word with one use of [type], from the message [eventId].
ConstructUses _word(ConstructUseTypeEnum type, String eventId) => ConstructUses(
  constructType: ConstructTypeEnum.vocab,
  lemma: eventId,
  category: 'verb',
  uses: [
    OneConstructUse(
      useType: type,
      lemma: eventId,
      form: eventId,
      constructType: ConstructTypeEnum.vocab,
      category: 'verb',
      xp: type.pointValue,
      metadata: ConstructUseMetaData(
        roomId: _roomId,
        eventId: eventId,
        timeStamp: DateTime.utc(2026, 1, 2),
      ),
    ),
  ],
);

/// Picking grammar-error exercises reads the message behind each correction,
/// and one the device has not saved is a request of its own. Since #10060 every
/// flagged word and automatic fix records a use too, and neither can become an
/// exercise.
void main() {
  sqfliteFfiInit();

  late Client client;

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = _Controller(client);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'batch',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                prevBatch: 'prev',
                events: [
                  for (
                    var i = 0;
                    i < AnalyticsPracticeConstants.targetsToGenerate;
                    i++
                  )
                    _correctedMessage('\$saved$i'),
                ],
              ),
            ),
          },
        ),
      ),
    );
    FakeMatrixApi.calledEndpoints.clear();
  });

  tearDown(() => client.dispose());

  Iterable<String> eventRequests() => FakeMatrixApi.calledEndpoints.keys.where(
    (endpoint) => endpoint.contains('/event/'),
  );

  /// Each lookup waits for a sync while the client has never finished one.
  Future<List<AnalyticsPracticeTarget>> pick(List<ConstructUses> words) async {
    List<AnalyticsPracticeTarget>? targets;
    final picking = GrammarErrorTargetGenerator.get(
      words,
    ).then((picked) => targets = picked);
    while (targets == null) {
      await client.handleSync(SyncUpdate(nextBatch: 'nudge'));
      await Future<void>.delayed(Duration.zero);
    }
    return picking;
  }

  test('a flagged word left as written is not looked up', () async {
    expect(await pick([_word(ConstructUseTypeEnum.ignIGC, r'$a')]), isEmpty);
    expect(eventRequests(), isEmpty);

    // Control: a correction is, so the check above can fail.
    await pick([_word(ConstructUseTypeEnum.corIGC, r'$b')]);
    expect(eventRequests(), isNotEmpty);
  });

  test('lookups stop once the session has its exercises', () async {
    final targets = await pick([
      for (var i = 0; i < AnalyticsPracticeConstants.targetsToGenerate; i++)
        _word(ConstructUseTypeEnum.corIGC, '\$saved$i'),
      _word(ConstructUseTypeEnum.corIGC, r'$notSaved'),
    ]);

    expect(targets, hasLength(AnalyticsPracticeConstants.targetsToGenerate));
    expect(eventRequests(), isEmpty);
  });
}

class _Controller implements PangeaController {
  _Controller(Client client) : matrixState = _State(client);

  @override
  final MatrixState matrixState;

  @override
  final UserController userController = _User();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _State implements MatrixState {
  _State(this.client);

  @override
  final Client client;

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_State';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _User implements UserController {
  @override
  LanguageModel? get userL1 =>
      LanguageModel(langCode: 'en', displayName: 'English');

  @override
  LanguageModel? get userL2 =>
      LanguageModel(langCode: 'es', displayName: 'Spanish');

  @override
  String? get userL2Code => 'es';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
