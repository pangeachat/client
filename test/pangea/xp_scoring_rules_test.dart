import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_edit_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/completed_it_step_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'xp_scoring_fixtures.dart';

/// The agreed scoring rules (#10060): what a use is worth, and what a sent
/// message records for the words writing assistance touched.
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
      final choreo = recordOf(typed: 'yo come pan', from: 'come', to: 'como');
      expect(scored('yo como pan', choreo), {
        'yo': own,
        'como': corrected,
        'pan': own,
      });
    });

    test('accepted translation, over several words', () {
      final choreo = recordOf(
        typed: 'quiero the house',
        from: 'the house',
        to: 'la casa',
        type: ReplacementTypeEnum.translation,
      );
      expect(scored('quiero la casa', choreo), {
        'quiero': own,
        'la': ['corIt:1'],
        'casa': ['corIt:1'],
      });
    });

    test('accepted orchestrator suggestion', () {
      final choreo = ChoreoRecordModel(
        choreoSteps: [],
        openMatches: [],
        originalText: '',
      )..addSuggestionString('quiero pan');
      expect(scored('quiero pan', choreo), {
        'quiero': ['sug:1'],
        'pan': ['sug:1'],
      });
    });

    test('translation from the retired flow, which kept no place', () {
      final choreo = ChoreoRecordModel(
        choreoSteps: [
          ChoreoRecordStepModel(
            itStep: const CompletedITStepModel([
              ContinuanceModel(
                probability: 1,
                level: 1,
                text: 'la casa',
                description: '',
                indexSavedByServer: 0,
                wasClicked: true,
                inDictionary: true,
                hasInfo: false,
                gold: true,
              ),
            ], chosen: 0),
          ),
        ],
        openMatches: [],
        originalText: 'quiero la casa',
      );
      expect(scored('quiero la casa', choreo), {
        'quiero': own,
        'la': ['corIt:1'],
        'casa': ['corIt:1'],
      });
    });

    test('where a character takes several code points', () {
      final emoji = recordOf(
        typed: '👩‍👩‍👧 yo come pan',
        from: 'come',
        to: 'como',
      );
      expect(
        scored('👩‍👩‍👧 yo como pan', emoji, words: RegExp('yo|como|pan')),
        {'yo': own, 'como': corrected, 'pan': own},
      );

      final hindi = recordOf(
        typed: 'मैं हिन्दी सीखता हूँ',
        from: 'सीखता',
        to: 'सीखती',
      );
      expect(scored('मैं हिन्दी सीखती हूँ', hindi), {
        'मैं': own,
        'हिन्दी': own,
        'सीखती': corrected,
        'हूँ': own,
      });
    });
  });

  group('an automatic fix pays a correction for the words it changed', () {
    ChoreoRecordModel automatic(
      String typed,
      String from,
      String to,
      ReplacementTypeEnum type,
    ) => recordOf(
      typed: typed,
      from: from,
      to: to,
      status: PangeaMatchStatusEnum.automatic,
      type: type,
    );

    test('to punctuation, accents or capitals', () {
      for (final type in [
        ReplacementTypeEnum.punct,
        ReplacementTypeEnum.diacritics,
        ReplacementTypeEnum.cap,
      ]) {
        final choreo = automatic('un cafe solo', 'cafe', 'café', type);
        expect(scored('un café solo', choreo), {
          'un': own,
          'café': fixed,
          'solo': own,
        }, reason: type.name);
      }
    });

    test("and full XP for the learner's own words it carries", () {
      const typed = 'que haces hoy';
      const sent = '¿Qué haces hoy?';
      expect(
        scored(sent, automatic(typed, typed, sent, ReplacementTypeEnum.punct)),
        {'Qué': fixed, 'haces': own, 'hoy': fixed},
      );

      // "a" is in "vas" too, so the server sends the word beside it.
      final accent = automatic(
        'vas a la plage',
        'a la',
        'à la',
        ReplacementTypeEnum.diacritics,
      );
      expect(scored('vas à la plage', accent), {
        'vas': own,
        'à': fixed,
        'la': own,
        'plage': own,
      });
    });

    test('in a script without spaces', () {
      final choreo = automatic(
        '今天很好',
        '今天很好',
        '今天很好。',
        ReplacementTypeEnum.punct,
      );
      expect(scored('今天很好。', choreo, words: RegExp('今天|很|好')), {
        '今天': own,
        '很': own,
        '好': fixed,
      });
    });

    test('also where it only puts in or takes out a mark', () {
      const type = ReplacementTypeEnum.punct;
      final put = automatic('hola amigo', 'hola', '¡hola', type);
      expect(scored('¡hola amigo', put), {'hola': fixed, 'amigo': own});

      final taken = automatic('hola, amigo', 'hola,', 'hola', type);
      expect(scored('hola amigo', taken), {'hola': fixed, 'amigo': own});

      final before = automatic('ven ¡hola', '¡hola', 'hola', type);
      expect(scored('ven hola', before), {'ven': own, 'hola': fixed});
    });

    test("also against the learner's own punctuation", () {
      final choreo = automatic(
        'un cafe!',
        'cafe',
        'café',
        ReplacementTypeEnum.diacritics,
      );
      expect(scored('un café!', choreo), {'un': own, 'café': fixed});
    });

    test('also within one character built from several letters', () {
      // Korean "하" to "한", which adds its last letter.
      const typed = '\u1112\u1161';
      const sent = '$typed\u11AB';
      final choreo = automatic(typed, typed, sent, ReplacementTypeEnum.spell);
      expect(scored(sent, choreo), {sent: fixed});
    });

    test('but not for the word across an apostrophe', () {
      final choreo = automatic(
        "l'ecole ferme",
        "l'ecole",
        "l'école",
        ReplacementTypeEnum.diacritics,
      );
      expect(scored("l'école ferme", choreo, words: RegExp("l'|école|ferme")), {
        "l'": own,
        'école': fixed,
        'ferme': own,
      });
    });

    test('but not where it only moves the spaces', () {
      const type = ReplacementTypeEnum.punct;
      final apart = automatic('ven porfavor', 'porfavor', 'por favor', type);
      expect(scored('ven por favor', apart), {
        'ven': own,
        'por': own,
        'favor': own,
      });

      final together = automatic('ven a hora', 'a hora', 'ahora', type);
      expect(scored('ven ahora', together), {'ven': own, 'ahora': own});
    });

    test('also where it leaves fewer letters', () {
      final choreo = automatic(
        'mon coeur bat',
        'mon coeur',
        'mon cœur',
        ReplacementTypeEnum.spell,
      );
      expect(scored('mon cœur bat', choreo), {
        'mon': own,
        'cœur': fixed,
        'bat': own,
      });
    });

    test('but not once undone, though applied with another', () {
      final choreo =
          ChoreoRecordModel(
              choreoSteps: [],
              openMatches: [],
              originalText: 'hola mama voy',
            )
            // Fixes applied together put their whole change on the first.
            ..addRecord(
              'Hola mamá voy',
              match: match(
                offset: 0,
                length: 4,
                choice: 'Hola',
                status: PangeaMatchStatusEnum.automatic,
                type: ReplacementTypeEnum.cap,
              ),
            )
            ..addRecord(
              'Hola mamá voy',
              match: match(
                offset: 5,
                length: 4,
                choice: 'mamá',
                status: PangeaMatchStatusEnum.automatic,
                type: ReplacementTypeEnum.diacritics,
              ),
            );
      expect(scored('Hola mamá voy', choreo), {
        'Hola': fixed,
        'mamá': fixed,
        'voy': own,
      });

      choreo.undoCorrection(
        choreo.choreoSteps.first,
        textAfter: 'hola mamá voy',
      );
      expect(scored('hola mamá voy', choreo), {
        'hola': own,
        'mamá': fixed,
        'voy': own,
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
        expect(scored('hola amigo', choreo), {'hola': own, 'amigo': own});
      }
    });

    test('a short word spelled inside a corrected one', () {
      final choreo = recordOf(
        typed: 'ola voy a la playa',
        from: 'ola',
        to: 'hola',
      );
      expect(scored('hola voy a la playa', choreo), {
        'hola': corrected,
        'voy': own,
        'a': own,
        'la': own,
        'playa': own,
      });
    });

    test('the same word written right elsewhere, after later edits moved '
        'both', () {
      final choreo = recordOf(typed: 'cafe y café', from: 'cafe', to: 'café')
        ..addLearnerEdit(before: 'café y café', after: 'quiero un café y café');
      expect(scored('quiero un café y café', choreo), {
        'quiero': own,
        'un': own,
        'café': [...corrected, ...own],
        'y': own,
      });
    });

    test("words typed after the record's last step", () {
      // What records held before #9877.
      final choreo = recordOf(typed: 'yo come', from: 'come', to: 'como');
      for (final sent in ['yo como a la una', 'hoy yo como']) {
        final words = scored(sent, choreo);
        expect(words.remove('como'), corrected, reason: sent);
        expect(words.values, everyElement(own), reason: sent);
      }
    });

    test('a choice looked at and not taken', () {
      final choice = match(
        offset: 3,
        length: 4,
        choice: 'come',
        status: PangeaMatchStatusEnum.accepted,
      );
      final choreo =
          ChoreoRecordModel(
            choreoSteps: [],
            openMatches: [],
            originalText: 'yo come',
          )..addRecord(
            'yo come',
            match: PangeaMatch(
              match: choice.match,
              status: PangeaMatchStatusEnum.viewed,
            ),
          );
      expect(scored('yo come', choreo), {'yo': own, 'come': own});
    });

    test('a stored edit that does not fit its text', () {
      final choreo = ChoreoRecordModel(
        choreoSteps: [
          ChoreoRecordStepModel(
            edits: const ChoreoEditModel(offset: 18, length: 1, insert: 'o'),
          ),
        ],
        openMatches: [],
        originalText: 'yo como',
      );
      expect(scored('yo como', choreo), {'yo': own, 'como': own});
    });

    test('a correction the record does not hold where it says', () {
      for (final offset in [-1, 0, 40]) {
        final choreo =
            ChoreoRecordModel(
              choreoSteps: [],
              openMatches: [],
              originalText: 'yo come',
            )..addRecord(
              'yo como',
              match: match(
                offset: offset,
                length: 4,
                choice: 'como',
                status: PangeaMatchStatusEnum.accepted,
              ),
            );
        expect(scored('yo como', choreo), {
          'yo': own,
          'como': own,
        }, reason: '$offset');
      }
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
        match(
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
        expect(scored('yo come pan', flagged('yo come pan', 'come', status)), {
          'yo': own,
          'come': ignored,
          'pan': own,
        }, reason: status.name);
      }
    });

    test('a translation left untaken', () {
      final choreo = flagged(
        'quiero bread',
        'bread',
        PangeaMatchStatusEnum.open,
        type: ReplacementTypeEnum.translation,
      );
      expect(scored('quiero bread', choreo)['bread'], ['ignIt:0']);
    });

    test('in a script whose characters take several code points', () {
      const text = 'मैं हिन्दी सीखती हूँ';
      final choreo = flagged(text, 'सीखती', PangeaMatchStatusEnum.open);
      expect(scored(text, choreo), {
        'मैं': own,
        'हिन्दी': own,
        'सीखती': ignored,
        'हूँ': own,
      });
    });
  });

  test('the record read back from the message scores as it did when sent', () {
    final choreo = recordOf(typed: 'yo come pan', from: 'come', to: 'como');
    choreo.openMatches.add(
      match(
        offset: 8,
        length: 3,
        choice: 'x',
        status: PangeaMatchStatusEnum.viewed,
      ),
    );
    final sent = {'yo': own, 'como': corrected, 'pan': ignored};
    expect(scored('yo como pan', choreo), sent);
    expect(scored('yo como pan', readBack(choreo)), sent);

    // An older message says so in two keys.
    final older = jsonEncode(
      choreo.toJson(),
    ).replaceAll(r'\"selected_at\"', r'\"selected\":true,\"timestamp\"');
    expect(older, contains('timestamp'));
    expect(
      scored('yo como pan', ChoreoRecordModel.fromJson(jsonDecode(older))),
      sent,
    );
  });
}
