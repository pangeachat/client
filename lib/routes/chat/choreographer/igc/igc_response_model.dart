import 'package:characters/characters.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/grapheme_offset_index.dart';

/// The server addresses each span in Unicode code points; the client, and the
/// choreo record it saves, in grapheme clusters. This model is where the two
/// meet: [IGCResponseModel.fromJson] converts in, [toJson] converts back out
/// for feedback reruns.
class IGCResponseModel extends BaseResponse {
  final String originalInput;
  final String? fullTextCorrection;
  final List<PangeaMatch> matches;
  final String userL1;
  final String userL2;

  /// Whether interactive translation is enabled.
  /// Defaults to true for V2 responses which don't include this field.
  final bool enableIT;

  /// Whether in-context grammar is enabled.
  /// Defaults to true for V2 responses which don't include this field.
  final bool enableIGC;

  IGCResponseModel({
    required this.originalInput,
    required this.fullTextCorrection,
    required this.matches,
    required this.userL1,
    required this.userL2,
    this.enableIT = true,
    this.enableIGC = true,
  });

  factory IGCResponseModel.fromJson(Map<String, dynamic> json) {
    final String originalInput = json["original_input"];
    return IGCResponseModel(
      matches: json["matches"] != null
          ? _withoutOverlaps(
              _withoutRewritesTypedAsAutomatic(
                (json["matches"] as Iterable).map<PangeaMatch>((e) {
                  final serverMatch = PangeaMatch.fromJson(
                    e as Map<String, dynamic>,
                    fullText: originalInput,
                  );
                  return PangeaMatch(
                    match: _codepointsToGraphemes(serverMatch.match),
                    status: serverMatch.status,
                  );
                }).toList(),
              ),
            )
          : [],
      originalInput: originalInput,
      fullTextCorrection: json["full_text_correction"],
      userL1: json[ModelKey.userL1],
      userL2: json[ModelKey.userL2],
      // V2 responses don't include these fields; default to true
      enableIT: json[ChoreoConstants.enableIT] ?? true,
      enableIGC: json[ChoreoConstants.enableIGC] ?? true,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    "original_input": originalInput,
    "full_text_correction": fullTextCorrection,
    // Serialize as flat SpanData objects matching server's SpanDataV2 schema
    "matches": matches
        .map((e) => _graphemesToCodepoints(e.match).toJson())
        .toList(),
    ModelKey.userL1: userL1,
    ModelKey.userL2: userL2,
    ChoreoConstants.enableIT: enableIT,
    ChoreoConstants.enableIGC: enableIGC,
  };

  /// Punctuation, capitalization and accent corrections are applied the moment
  /// they arrive, without asking ([ReplacementTypeEnum.isAutoApply]), which is
  /// safe only because those types leave the words alone. One of them that
  /// adds or removes letters is a rewrite under the wrong label: a learner's
  /// "Te gusta patinar?" went out as "Te gusta patinar¿Te gusta patinar?"
  /// when a punctuation correction replaced the "?" with the whole question
  /// (#9877). Such a span is dropped and reported, so a server that breaks
  /// the contract costs the learner a suggestion rather than their words.
  /// Letters are counted per character as drawn, so a change of accent or
  /// case, in any script, keeps the count.
  static List<PangeaMatch> _withoutRewritesTypedAsAutomatic(
    List<PangeaMatch> matches,
  ) {
    final kept = <PangeaMatch>[];
    final dropped = <Map<String, Object>>[];
    for (final match in matches) {
      final span = match.match;
      final replacement = span.bestChoice?.value;
      final named = _letterCount(span.errorSpan);
      if (!span.type.isAutoApply ||
          replacement == null ||
          _letterCount(replacement) == named) {
        kept.add(match);
        continue;
      }
      // The counts and the type, never the text: learner content stays out
      // of Sentry.
      dropped.add({
        'type': span.type.name,
        'offset': span.offset,
        'length': span.length,
        'namedLetters': named,
        'replacementLetters': _letterCount(replacement),
      });
    }
    if (dropped.isNotEmpty) {
      ErrorHandler.logError(
        e: StateError(
          'IGC response has automatic corrections that add or remove letters',
        ),
        data: {'dropped': dropped},
      );
    }
    return kept;
  }

  static final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static int _letterCount(String text) =>
      text.characters.where(_letterOrDigit.hasMatch).length;

  /// Spans must never overlap: accepting a correction shifts every later span
  /// by the change in length, which walks a span nested inside it past its
  /// own text, even below zero, and the input field then fails to draw
  /// (#9256). Keeps the span that starts first (the longer one on a tie) and
  /// reports the rest, so a server that breaks the contract degrades to fewer
  /// suggestions rather than a broken composer. The kept spans stay in the
  /// server's order.
  static List<PangeaMatch> _withoutOverlaps(List<PangeaMatch> matches) {
    final byPosition = List.of(matches)
      ..sort((a, b) {
        final byOffset = a.match.offset.compareTo(b.match.offset);
        return byOffset != 0
            ? byOffset
            : b.match.length.compareTo(a.match.length);
      });

    final dropped = Set<PangeaMatch>.identity();
    PangeaMatch? previous;
    for (final match in byPosition) {
      if (previous != null &&
          match.match.offset < previous.match.offset + previous.match.length) {
        dropped.add(match);
        continue;
      }
      previous = match;
    }

    final kept = [
      for (final match in matches)
        if (!dropped.contains(match)) match,
    ];
    if (dropped.isNotEmpty) {
      ErrorHandler.logError(
        e: StateError(
          'IGC response has ${dropped.length} span(s) overlapping another',
        ),
        data: {
          'dropped': [
            for (final match in dropped)
              {'offset': match.match.offset, 'length': match.match.length},
          ],
          'kept': [
            for (final match in kept)
              {'offset': match.match.offset, 'length': match.match.length},
          ],
        },
      );
    }
    return kept;
  }

  /// A boundary that falls inside a grapheme cluster widens to take in the
  /// whole cluster, so a correction never splits a character.
  static SpanData _codepointsToGraphemes(SpanData span) {
    final index = GraphemeOffsetIndex.fromText(span.fullText);
    final codepointEnd = span.offset + span.length;
    if (span.offset < 0 ||
        span.length < 0 ||
        codepointEnd > index.codepointCount) {
      ErrorHandler.logError(
        e: RangeError(
          'IGC span [${span.offset}, $codepointEnd) lies outside its text '
          'of ${index.codepointCount} code points',
        ),
        data: {
          'offset': span.offset,
          'length': span.length,
          'codepointCount': index.codepointCount,
        },
      );
    }
    final start = index.graphemeStartOfCodepoint(span.offset);
    return span.copyWith(
      offset: start,
      length: index.graphemeEndOfCodepoint(codepointEnd) - start,
    );
  }

  static SpanData _graphemesToCodepoints(SpanData span) {
    final index = GraphemeOffsetIndex.fromText(span.fullText);
    final start = index.codepointStartOfGrapheme(span.offset);
    return span.copyWith(
      offset: start,
      length: index.codepointStartOfGrapheme(span.offset + span.length) - start,
    );
  }
}
