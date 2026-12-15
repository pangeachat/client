import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Membership, Room;

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// The agreed scoring rules (#10060): what a use is worth, and what a sent
/// message records for the words writing assistance touched.

/// One token per word of [text], at the code point offsets the server sends,
/// each showing one grammar feature besides its part of speech.
List<PangeaToken> _tokens(String text) => [
  for (final word in RegExp(r'\S+').allMatches(text))
    PangeaToken(
      text: PangeaTokenText.fromJson({
        'content': word.group(0)!,
        'offset': text.substring(0, word.start).runes.length,
      }),
      lemma: Lemma(text: word.group(0)!, saveVocab: true, form: word.group(0)!),
      pos: 'NOUN',
      morph: const {MorphFeaturesEnum.Number: 'Sing'},
    ),
];

PangeaMatch _match({
  required int offset,
  required int length,
  required String choice,
  required PangeaMatchStatusEnum status,
  ReplacementTypeEnum type = ReplacementTypeEnum.verbConjugation,
  String fullText = '',
}) => PangeaMatch(
  status: status,
  match: SpanData(
    message: null,
    shortMessage: null,
    choices: [
      SpanChoice(
        value: choice,
        type: SpanChoiceTypeEnum.suggestion,
        selected: !status.isOpen,
        timestamp: status.isOpen ? null : DateTime(2026, 12, 15),
      ),
    ],
    offset: offset,
    length: length,
    fullText: fullText,
    type: type,
    rule: null,
  ),
);

/// The record of [typed], with [from] corrected to [to].
ChoreoRecordModel _corrected({
  required String typed,
  required String from,
  required String to,
  PangeaMatchStatusEnum status = PangeaMatchStatusEnum.accepted,
  ReplacementTypeEnum type = ReplacementTypeEnum.verbConjugation,
}) {
  final at = typed.indexOf(from);
  return ChoreoRecordModel(
    choreoSteps: [],
    openMatches: [],
    originalText: typed,
  )..addRecord(
    typed.replaceFirst(from, to),
    match: _match(
      offset: at,
      length: to.length,
      choice: to,
      status: status,
      type: type,
    ),
  );
}

List<OneConstructUse> _uses(String text, ChoreoRecordModel? choreo) =>
    PangeaRepresentation(
      langCode: 'es',
      text: text,
      originalSent: true,
      originalWritten: true,
    ).vocabAndMorphUses(
      tokens: _tokens(text),
      choreo: choreo,
      metadata: ConstructUseMetaData(
        roomId: '!room:test',
        eventId: r'$event',
        timeStamp: DateTime(2026, 12, 15),
      ),
    );

/// Each word's uses as `type:xp`, the grammar ones marked with a `g`.
Map<String, List<String>> _byWord(List<OneConstructUse> uses) {
  final out = <String, List<String>>{};
  for (final use in uses) {
    final grammar = use.constructType == ConstructTypeEnum.morph ? 'g ' : '';
    (out[use.form!] ??= []).add('$grammar${use.useType.name}:${use.xp}');
  }
  return out;
}

const _own = ['wa:3', 'g wa:3', 'g wa:3'];

/// [choreo] as it comes back from the saved message, which is what a finished
/// activity is scored from.
ChoreoRecordModel _readBack(ChoreoRecordModel choreo) =>
    ChoreoRecordModel.fromJson(jsonDecode(jsonEncode(choreo.toJson())));

void main() {
  group('XP values', () {
    test('looking a word up pays no more than accepting a translation', () {
      expect(ConstructUseTypeEnum.click.pointValue, 1);
      expect(
        ConstructUseTypeEnum.click.pointValue,
        ConstructUseTypeEnum.corIt.pointValue,
      );
    });

    test('every wrong answer costs 1, but an unheard read-aloud nothing', () {
      for (final type in ConstructUseTypeEnum.values) {
        if (!type.name.startsWith('inc')) continue;
        expect(
          type.pointValue,
          type == ConstructUseTypeEnum.incRA ? 0 : -1,
          reason: type.name,
        );
      }
    });

    test('a stored use keeps its XP, and one stored without any reads as it '
        'always has', () {
      OneConstructUse stored(ConstructUseTypeEnum type, int? xp) =>
          OneConstructUse.fromJson({
            'useType': type.name,
            'constructType': 'vocab',
            'lemma': 'casa',
            'categories': 'noun',
            'timeStamp': '2025-01-01T00:00:00.000Z',
            'xp': ?xp,
          });

      expect(stored(ConstructUseTypeEnum.click, 2).xp, 2);
      expect(stored(ConstructUseTypeEnum.incL, -2).xp, -2);
      for (final type in [
        ConstructUseTypeEnum.incPA,
        ConstructUseTypeEnum.incWL,
        ConstructUseTypeEnum.incHWL,
        ConstructUseTypeEnum.incL,
      ]) {
        expect(stored(type, null).xp, -2, reason: type.name);
      }
      expect(stored(ConstructUseTypeEnum.corPA, null).xp, 5);
    });
  });

  group('a word writing assistance supplied earns on the word only', () {
    test('accepted correction', () {
      final choreo = _corrected(typed: 'yo come pan', from: 'come', to: 'como');
      expect(_byWord(_uses('yo como pan', choreo)), {
        'yo': _own,
        'como': ['corIGC:2'],
        'pan': _own,
      });
    });

    test('accepted translation, over several words', () {
      final choreo = _corrected(
        typed: 'quiero the house',
        from: 'the house',
        to: 'la casa',
        type: ReplacementTypeEnum.translation,
      );
      expect(_byWord(_uses('quiero la casa', choreo)), {
        'quiero': _own,
        'la': ['corIt:1'],
        'casa': ['corIt:1'],
      });
    });

    test('automatic fix to punctuation, accents or capitals', () {
      for (final type in [
        ReplacementTypeEnum.punct,
        ReplacementTypeEnum.diacritics,
        ReplacementTypeEnum.cap,
      ]) {
        final choreo = _corrected(
          typed: 'un cafe solo',
          from: 'cafe',
          to: 'café',
          status: PangeaMatchStatusEnum.automatic,
          type: type,
        );
        expect(_byWord(_uses('un café solo', choreo)), {
          'un': _own,
          'café': ['corIGC:2'],
          'solo': _own,
        }, reason: type.name);
      }
    });

    test('accepted orchestrator suggestion', () {
      final choreo = ChoreoRecordModel(
        choreoSteps: [],
        openMatches: [],
        originalText: '',
      )..addSuggestionString('quiero pan');
      expect(_byWord(_uses('quiero pan', choreo)), {
        'quiero': ['sug:1'],
        'pan': ['sug:1'],
      });
    });
  });

  group("the learner's own words keep their full rate", () {
    test('a message with no record, or nothing flagged', () {
      final unchanged = ChoreoRecordModel(
        choreoSteps: [],
        openMatches: [],
        originalText: 'hola amigo',
      );
      for (final choreo in [null, unchanged]) {
        expect(_byWord(_uses('hola amigo', choreo)), {
          'hola': _own,
          'amigo': _own,
        });
      }
    });

    test('a short word spelled inside a corrected one', () {
      final choreo = _corrected(
        typed: 'hola voy a la playa',
        from: 'hola',
        to: 'Hola',
        status: PangeaMatchStatusEnum.automatic,
        type: ReplacementTypeEnum.cap,
      );
      expect(_byWord(_uses('Hola voy a la playa', choreo)), {
        'Hola': ['corIGC:2'],
        'voy': _own,
        'a': _own,
        'la': _own,
        'playa': _own,
      });
    });

    test('the same word written right elsewhere, after later edits moved '
        'both', () {
      final choreo = _corrected(
        typed: 'cafe y café',
        from: 'cafe',
        to: 'café',
        status: PangeaMatchStatusEnum.automatic,
        type: ReplacementTypeEnum.diacritics,
      )..addLearnerEdit(before: 'café y café', after: 'quiero un café y café');
      // Both share a form, so read the uses in order.
      final uses = _uses(
        'quiero un café y café',
        choreo,
      ).where((u) => u.form == 'café');
      expect(uses.map((u) => u.useType.name), ['corIGC', 'wa', 'wa', 'wa']);
    });
  });

  group('a flagged word left as written records an ignored use at 0 XP', () {
    ChoreoRecordModel flagged(
      String text,
      String word,
      PangeaMatchStatusEnum status, {
      ReplacementTypeEnum type = ReplacementTypeEnum.verbConjugation,
    }) => ChoreoRecordModel(
      choreoSteps: [],
      openMatches: [
        _match(
          offset: text.substring(0, text.indexOf(word)).characters.length,
          length: word.characters.length,
          choice: 'x',
          status: status,
          type: type,
        ),
      ],
      originalText: text,
    );

    test('never opened, opened, or taken back', () {
      for (final status in [
        PangeaMatchStatusEnum.open,
        PangeaMatchStatusEnum.viewed,
        PangeaMatchStatusEnum.undo,
      ]) {
        expect(
          _byWord(_uses('yo come pan', flagged('yo come pan', 'come', status))),
          {
            'yo': _own,
            'come': ['ignIGC:0'],
            'pan': _own,
          },
          reason: status.name,
        );
      }
    });

    test('a translation left untaken', () {
      final choreo = flagged(
        'quiero bread',
        'bread',
        PangeaMatchStatusEnum.open,
        type: ReplacementTypeEnum.translation,
      );
      expect(_byWord(_uses('quiero bread', choreo))['bread'], ['ignIt:0']);
    });

    test('in a script whose characters take several code points', () {
      const text = 'मैं हिन्दी सीखती हूँ';
      final choreo = flagged(text, 'सीखती', PangeaMatchStatusEnum.open);
      final uses = _byWord(_uses(text, choreo));
      expect(uses['सीखती'], ['ignIGC:0']);
      expect(uses['हिन्दी'], _own);
      expect(uses['हूँ'], _own);
    });
  });

  test('the record read back from the message scores as it did when sent', () {
    final choreo = _corrected(typed: 'yo come pan', from: 'come', to: 'como');
    choreo.openMatches.add(
      _match(
        offset: 8,
        length: 3,
        choice: 'x',
        status: PangeaMatchStatusEnum.viewed,
      ),
    );
    final sent = _byWord(_uses('yo como pan', choreo));
    expect(sent['como'], ['corIGC:2']);
    expect(sent['pan'], ['ignIGC:0']);
    expect(_byWord(_uses('yo como pan', _readBack(choreo))), sent);
  });

  test('a message written in the composer, with several fixes applied at once '
      'and one suggestion left', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Disposing a choreographer stops text-to-speech, and an unanswered engine
    // call never returns.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => call.method.startsWith('get') ? [] : 1,
        );
    MatrixState.pangeaController = FakePangeaController();
    final client = await getTestClient();
    addTearDown(client.dispose);
    final room = Room(
      id: '!wa:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    final composer = Choreographer(inputFocus: FocusNode(), room: room);
    addTearDown(composer.dispose);
    // Waits out the read its orchestrator starts, which must not outlive the
    // client.
    await room.getTimeline();

    const typed = 'hola voy a tomar cafe pero no gusta el te';
    for (final char in typed.split('')) {
      composer.textController.text += char;
    }
    // Begins the record, as a check does, with nothing pasted.
    composer.onPaste('');
    Map<String, dynamic> match(String word, String choice, String type) => {
      ModelKey.offset: typed.indexOf(word),
      ModelKey.length: word.length,
      'choices': [
        {'value': choice, 'type': 'suggestion'},
      ],
      'type': type,
    };
    composer.igcController.loadResponse(
      IGCResponseModel.fromJson({
        'original_input': typed,
        'full_text_correction': null,
        'matches': [
          match('hola', '¡Hola!', 'punct'),
          match('cafe', 'café', 'diacritics'),
          match('gusta', 'me gusta', 'verb_conjugation'),
          match('el te', 'el té', 'diacritics'),
        ],
        ModelKey.userL1: 'en',
        ModelKey.userL2: 'es',
      }),
      checkedText: typed,
    );
    await composer.igcController.acceptNormalizationMatches();
    await pumpEventQueue();

    final message = composer.textController.text;
    expect(message, '¡Hola! voy a tomar café pero no gusta el té');
    composer.textController.setSystemText('', EditTypeEnum.other);
    final record = (await composer.getMessageContent(message)).choreo!;

    for (final choreo in [record, _readBack(record)]) {
      expect(_byWord(_uses(message, choreo)), {
        '¡Hola!': ['corIGC:2'],
        'voy': _own,
        'a': _own,
        'tomar': _own,
        'café': ['corIGC:2'],
        'pero': _own,
        'no': _own,
        'gusta': ['ignIGC:0'],
        'el': ['corIGC:2'],
        'té': ['corIGC:2'],
      });
    }
  });
}
