import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/lemma_use_example_messages.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_target_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_audio_target_generator.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

const _roomId = '!room:fakeServer.notExisting';

OneConstructUse _use(String lemma, ConstructUseTypeEnum type) =>
    OneConstructUse(
      useType: type,
      lemma: lemma,
      form: lemma,
      constructType: ConstructTypeEnum.vocab,
      category: 'noun',
      xp: type.pointValue,
      metadata: ConstructUseMetaData(
        roomId: _roomId,
        eventId: '\$$lemma',
        timeStamp: DateTime(2026, 12, 15),
      ),
    );

ConstructUses _word(OneConstructUse use) => ConstructUses(
  constructType: use.constructType,
  lemma: use.lemma,
  category: use.category,
  uses: [use],
);

/// A flagged word left as written records an ignored use at 0 XP (#10060).
/// It is a mistake, so it is not counted among the words the learner used, and
/// its message, which shows it uncorrected, is no example of the word.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUp(() async {
    client = await getTestClient();
    addTearDown(client.dispose);
    client.rooms.add(Room(id: _roomId, client: client));
    MatrixState.pangeaController = FakePangeaController(client: client);
  });

  final sent = [
    _use('perro', ConstructUseTypeEnum.wa),
    _use('gatto', ConstructUseTypeEnum.ignIGC),
    _use('house', ConstructUseTypeEnum.ignIt),
  ];

  test('it is not one of the new words a message collected', () async {
    expect(
      await _Service(
        client,
        sent,
      ).getNewConstructCount(sent, ConstructTypeEnum.vocab, 'es'),
      1,
    );
  });

  test("it is not one of the session card's words", () {
    final card = ActivitySummaryAnalyticsModel()..addConstructs('@me', sent);
    expect(card.constructs['@me']!.toJsonList().map((w) => w['lemma']), [
      'perro',
    ]);
  });

  test('it gets no listening exercise on its own', () async {
    final targets = await VocabAudioTargetGenerator.get([
      for (final use in sent) _word(use),
    ]);
    expect(targets.map((t) => t.target.tokens.single.lemma.text), ['perro']);
  });

  test('its message is not read for an example or an exercise', () async {
    final read = <String>{};
    Future<void> readsOf(OneConstructUse use) async {
      FakeMatrixApi.calledEndpoints.clear();
      await _withSyncs(client, [
        GrammarErrorTargetGenerator.get([_word(use)]),
        ExampleMessageUtil.getExampleMessage(_word(use)),
        ExampleMessageUtil.getExampleMessages(_word(use), client, 1),
        LemmaUseExampleMessagesState.collectExampleMessages([use], (use) async {
          read.add(use.lemma);
          return null;
        }),
      ]);
      if (FakeMatrixApi.calledEndpoints.keys.any(
        (endpoint) => endpoint.contains('/event/'),
      )) {
        read.add('${use.lemma} requested');
      }
    }

    await readsOf(_use('gatto', ConstructUseTypeEnum.ignIGC));
    await readsOf(_use('house', ConstructUseTypeEnum.ignIt));
    expect(read, isEmpty);

    // Control: a corrected word's message is, so the check above can fail.
    await readsOf(_use('gato', ConstructUseTypeEnum.corIGC));
    expect(read, {'gato', 'gato requested'});
  });
}

/// Waits for [lookups], which each wait for a sync while the client has never
/// finished one.
Future<void> _withSyncs(Client client, List<Future<void>> lookups) async {
  var done = false;
  final all = Future.wait(lookups).whenComplete(() => done = true);
  while (!done) {
    await client.handleSync(SyncUpdate(nextBatch: 'next'));
    await Future<void>.delayed(Duration.zero);
  }
  await all;
}

/// A store that holds [_stored] and nothing else.
class _Service extends AnalyticsDataService {
  _Service(super.client, this._stored)
    : super(databaseBuilder: (_) => Completer<AnalyticsDatabase>().future) {
    initCompleter.complete();
  }

  final List<OneConstructUse> _stored;

  @override
  Set<ConstructIdentifier> get blockedConstructs => const {};

  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    List<ConstructIdentifier> ids,
    String language,
  ) async => {
    for (final use in _stored)
      if (ids.contains(use.identifier)) use.identifier: _word(use),
  };
}
