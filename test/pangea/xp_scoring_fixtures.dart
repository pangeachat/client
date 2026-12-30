import 'dart:convert';

import 'package:characters/characters.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';

/// What a word earns, as [scored] shows it.
const own = ['wa:3', 'g wa:3', 'g wa:3'];
const corrected = ['corIGC:2'];
const fixed = ['wa:2'];
const ignored = ['ignIGC:0'];

/// One token per word of [text], which [words] finds where spaces do not, at
/// the code point offsets the server sends. Each shows one grammar feature
/// besides its part of speech.
List<PangeaToken> _tokens(String text, RegExp? words) => [
  for (final word in (words ?? RegExp(r'[^\s¡!¿?.]+')).allMatches(text))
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

/// What each word of the sent [text] records, as `type:xp`, with its grammar
/// uses marked `g`.
Map<String, List<String>> scored(
  String text,
  ChoreoRecordModel? choreo, {
  RegExp? words,
}) {
  final uses =
      PangeaRepresentation(
        langCode: 'es',
        text: text,
        originalSent: true,
        originalWritten: true,
      ).vocabAndMorphUses(
        tokens: _tokens(text, words),
        choreo: choreo,
        metadata: ConstructUseMetaData(
          roomId: '!room:test',
          eventId: r'$event',
          timeStamp: DateTime(2026, 12, 15),
        ),
      );
  final out = <String, List<String>>{};
  for (final use in uses) {
    final grammar = use.constructType == ConstructTypeEnum.morph ? 'g ' : '';
    (out[use.form!] ??= []).add('$grammar${use.useType.name}:${use.xp}');
  }
  return out;
}

/// [choreo] as it comes back from the saved message, which is what a finished
/// activity is scored from.
ChoreoRecordModel readBack(ChoreoRecordModel choreo) =>
    ChoreoRecordModel.fromJson(jsonDecode(jsonEncode(choreo.toJson())));

PangeaMatch match({
  required int offset,
  required int length,
  required String choice,
  required PangeaMatchStatusEnum status,
  ReplacementTypeEnum type = ReplacementTypeEnum.verbConjugation,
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
    fullText: '',
    type: type,
    rule: null,
  ),
);

/// The record of [typed] with the first [from] replaced by [to], which is
/// counted in grapheme clusters, as a match is.
ChoreoRecordModel recordOf({
  required String typed,
  required String from,
  required String to,
  PangeaMatchStatusEnum status = PangeaMatchStatusEnum.accepted,
  ReplacementTypeEnum type = ReplacementTypeEnum.verbConjugation,
}) =>
    ChoreoRecordModel(choreoSteps: [], openMatches: [], originalText: typed)
      ..addRecord(
        typed.replaceFirst(from, to),
        match: match(
          offset: typed.substring(0, typed.indexOf(from)).characters.length,
          length: to.characters.length,
          choice: to,
          status: status,
          type: type,
        ),
      );
