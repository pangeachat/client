import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/completed_it_step_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/grapheme_offset_index.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// this class is contained within a [RepresentationEvent]
/// this event is the child of a [EventTypes.Message]
/// the event has two potential children events -
/// [PangeaTokensEvent] and [PangeaIGCEvent]
/// these events contain [PangeaMessageTokens] and [ChoreoRecordModel], respectively.
class PangeaRepresentation {
  /// system-detected language, possibly condensed from a list,
  /// but only with high certainty
  /// cannot be "unk"
  String langCode;

  /// final sent text
  /// if this was a process, a [PangeaIGCEvent] will contain changes
  String text;

  bool originalSent;
  bool originalWritten;

  /// this representation supersedes the message's sent representation for
  /// language identity and interactive tokens (e.g. a re-tokenization from
  /// token-info feedback); it may be authored by a user other than the
  /// message sender. never claims [originalSent] — provenance, choreo, and
  /// analytics consumers keep reading the embedded original.
  bool isCorrection;

  // a representation can be create via speech to text on the original message
  SpeechToTextResponseModel? speechToText;

  /// tokens embedded directly in the representation content, so the event is
  /// complete on arrival — no separate child tokens event to race or orphan.
  /// corrections embed their tokens, and so does a sender that posts its sent
  /// text's tokens after the message (#10012). other representations, such as
  /// translations, keep tokens in child [PangeaTokensEvent]s.
  PangeaMessageTokens? tokens;

  // how do we know which representation was sent by author?
  // RepresentationEvent.text == PangeaMessageEvent.event.body, less a reply's
  // quoted fallback (PangeaMessageEvent.bodyWithoutReplyFallback)
  // use: to know whether directUse

  // how do we know which representation was original L1 message that was translated (if it exists)?
  // (of l2 rep) RepresentationEvent.igc.steps.first.text = RepresentationEvent.text (of L1 rep)
  // use: for base text for future translations

  // os = true and ow = false
  // rep that went through IGC/IT

  // os = false and ow = false
  // rep added by other user

  // os = true and ow = true
  // potentially L1 language use, maybe with limited IGC, and ignored out of target cries
  // potentially perfect L2 use

  // os = false and ow = true
  // L1 message that then went through significant IGC and/or IT
  // L2 message with errors that went through IGC

  PangeaRepresentation({
    required this.langCode,
    required this.text,
    required this.originalSent,
    required this.originalWritten,
    this.isCorrection = false,
    this.speechToText,
    this.tokens,
  });

  factory PangeaRepresentation.fromJson(Map<String, dynamic> json) {
    return PangeaRepresentation(
      langCode: json[_langCodeKey],
      text: json[_textKey],
      originalSent: json[_originalSentKey] ?? false,
      originalWritten: json[_originalWrittenKey] ?? false,
      isCorrection: json[_isCorrectionKey] ?? false,
      speechToText: json[_speechToTextKey] == null
          ? null
          : SpeechToTextResponseModel.fromJson(json[_speechToTextKey]),
      tokens: json[_tokensKey] == null
          ? null
          : PangeaMessageTokens.fromJson(
              Map<String, dynamic>.from(json[_tokensKey]),
            ),
    );
  }

  static const _textKey = "txt";
  static const _langCodeKey = "lang";
  static const _originalSentKey = "snt";
  static const _originalWrittenKey = "wrttn";
  static const _isCorrectionKey = "crctn";
  static const _speechToTextKey = "stt";
  static const _tokensKey = "tkns";

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{};
    data[_textKey] = text;
    data[_langCodeKey] = langCode;
    if (originalSent) data[_originalSentKey] = originalSent;
    if (originalWritten) data[_originalWrittenKey] = originalWritten;
    if (isCorrection) data[_isCorrectionKey] = isCorrection;
    if (speechToText != null) {
      data[_speechToTextKey] = speechToText!.toJson();
    }
    if (tokens != null) {
      data[_tokensKey] = tokens!.toJson();
    }
    return data;
  }

  bool get langCodeMatchesL2 =>
      langCode.split("-").first ==
      MatrixState.pangeaController.userController.userL2?.langCodeShort;

  /// Get construct uses for the message that weren't captured during language assistance.
  /// Takes a list of tokens and a choreo record, which is searched
  /// through for each token for its construct use type.
  /// Also takes either an event (typically when the Representation itself is
  /// available) or construct use metadata (when the event is not available,
  /// i.e. immediately after message send) to create the construct use.
  List<OneConstructUse> vocabAndMorphUses({
    required List<PangeaToken> tokens,
    Event? event,
    ConstructUseMetaData? metadata,
    ChoreoRecordModel? choreo,
  }) {
    // missing vital info so return
    if (event?.roomId == null && metadata?.roomId == null) {
      // debugger(when: kDebugMode);
      return [];
    }

    metadata ??= ConstructUseMetaData(
      roomId: event!.roomId!,
      eventId: event.eventId,
      timeStamp: event.originServerTs,
    );

    final tokensToSave = _filterTokensToSave(tokens, choreo);

    final List<OneConstructUse> uses = [];
    if (choreo == null) {
      for (final token in tokensToSave) {
        uses.addAll(
          token.allUses(
            ConstructUseTypeEnum.wa,
            metadata,
            ConstructUseTypeEnum.wa.pointValue,
          ),
        );
      }
      return uses;
    }

    // Tokens count code points; a match counts grapheme clusters.
    final offsets = GraphemeOffsetIndex.fromText(text);
    final recordHoldsText = choreo.stepText() == text;
    final correctedSpans = [
      for (var i = 0; i < choreo.choreoSteps.length; i++)
        recordHoldsText ? choreo.correctedSpan(i) : null,
    ];
    for (final token in tokensToSave) {
      final start = offsets.graphemeStartOfCodepoint(token.text.offset);

      // Still flagged when the message went out: the learner left it as
      // written.
      final openMatch = choreo.openMatches.firstWhereOrNull(
        (match) => match.overlapsTokenSpan(start, token.text.length),
      );
      if (openMatch != null) {
        uses.add(token.toVocabUse(_ignoredUseType(openMatch), metadata, 0));
        continue;
      }

      final step = _getStepForToken(token, start, choreo, correctedSpans);
      uses.addAll(
        _getUsesForToken(token, metadata, step, choreo.suggestionStrings),
      );
    }

    return uses;
  }

  List<PangeaToken> _filterTokensToSave(
    List<PangeaToken> tokens,
    ChoreoRecordModel? choreo,
  ) {
    final excludedStrings = choreo?.pastedStrings ?? {};
    return tokens
        .where(
          (token) =>
              token.lemma.saveVocab &&
              !excludedStrings.any(
                (excluded) => excluded.toLowerCase().contains(
                  token.text.content.toLowerCase(),
                ),
              ),
        )
        .toList();
  }

  /// The step that supplied [token], which starts at grapheme [start], or null
  /// when the learner wrote it. [correctedSpans] holds
  /// [ChoreoRecordModel.correctedSpan] for each step: the text alone would
  /// claim the learner's own "a" for a correction to "Hola".
  ChoreoRecordStepModel? _getStepForToken(
    PangeaToken token,
    int start,
    ChoreoRecordModel choreo,
    List<({int start, int end})?> correctedSpans,
  ) {
    ChoreoRecordStepModel? tokenStep;
    for (final (i, step) in choreo.choreoSteps.indexed) {
      final igcMatch = step.acceptedOrIgnoredMatch;
      final itStep = step.itStep;
      if (itStep == null &&
          (igcMatch == null ||
              igcMatch.status == PangeaMatchStatusEnum.viewed)) {
        continue;
      }

      final choices = step.choices;
      if (choices == null || choices.isEmpty) {
        continue;
      }

      final span = correctedSpans[i];
      final stepContainsToken =
          step.selectedChoice?.contains(token.text.content) == true &&
          (span == null ||
              (start < span.end && start + token.text.length > span.start));

      // if the step contains the token, and the token hasn't been assigned a step
      // (or the assigned step is an IGC step, but an IT step contains the token)
      // then assign the token to the step
      if (stepContainsToken &&
          (tokenStep == null ||
              (tokenStep.itStep == null && step.itStep != null))) {
        tokenStep = step;
      }
    }
    return tokenStep;
  }

  /// What [token] earns. A word a tool supplied or corrected records the word
  /// alone, because the tool supplied its grammar too
  /// (analytics-system.instructions.md, "What earns XP").
  List<OneConstructUse> _getUsesForToken(
    PangeaToken token,
    ConstructUseMetaData metadata,
    ChoreoRecordStepModel? tokenStep,
    Set<String> suggestionStrings,
  ) {
    if (suggestionStrings.any(
      (s) => s.toLowerCase().contains(token.text.content.toLowerCase()),
    )) {
      return [
        token.toVocabUse(
          ConstructUseTypeEnum.sug,
          metadata,
          ConstructUseTypeEnum.sug.pointValue,
        ),
      ];
    }

    if (tokenStep == null) {
      // if the token wasn't found in any IT or IGC step, so it was wa
      return token.allUses(
        ConstructUseTypeEnum.wa,
        metadata,
        ConstructUseTypeEnum.wa.pointValue,
      );
    }

    final status = tokenStep.acceptedOrIgnoredMatch?.status;
    if (status != null &&
        status != PangeaMatchStatusEnum.accepted &&
        status != PangeaMatchStatusEnum.automatic) {
      return [
        token.toVocabUse(
          _ignoredUseType(tokenStep.acceptedOrIgnoredMatch!),
          metadata,
          0,
        ),
      ];
    }

    if (tokenStep.itStep != null) {
      return _getUsesForITToken(token, tokenStep.itStep!, metadata);
    } else if (tokenStep.acceptedOrIgnoredMatch!.match.choices != null) {
      return _getUsesForIGCToken(
        token,
        tokenStep.acceptedOrIgnoredMatch!,
        metadata,
      );
    }

    return [];
  }

  List<OneConstructUse> _getUsesForITToken(
    PangeaToken token,
    CompletedITStepModel itStep,
    ConstructUseMetaData metadata,
  ) {
    final selectedChoices = itStep.continuances.where(
      (choice) => choice.wasClicked,
    );

    if (selectedChoices.isEmpty) {
      return [token.toVocabUse(ConstructUseTypeEnum.ignIt, metadata, 0)];
    }

    final numCorrectChoices = selectedChoices
        .where((choice) => choice.gold)
        .length;

    final numIncorrectChoices = selectedChoices.length - numCorrectChoices;
    return [
      if (numCorrectChoices > 0)
        token.toVocabUse(
          ConstructUseTypeEnum.corIt,
          metadata,
          ConstructUseTypeEnum.corIt.pointValue * numCorrectChoices,
        ),
      if (numIncorrectChoices > 0)
        token.toVocabUse(
          ConstructUseTypeEnum.incIt,
          metadata,
          ConstructUseTypeEnum.incIt.pointValue * numIncorrectChoices,
        ),
    ];
  }

  /// Writing assistance returns grammar corrections and translations from the
  /// same endpoint, so the edit's [ReplacementTypeEnum] is the only thing left
  /// that tells them apart — the interactive-translation flow that used to
  /// carry the distinction is gone. Word-choice and style edits still report as
  /// grammar corrections; see pangeachat/.github#479.
  ConstructUseTypeEnum _ignoredUseType(PangeaMatch match) =>
      match.isTranslationMatch
      ? ConstructUseTypeEnum.ignIt
      : ConstructUseTypeEnum.ignIGC;

  List<OneConstructUse> _getUsesForIGCToken(
    PangeaToken token,
    PangeaMatch match,
    ConstructUseMetaData metadata,
  ) {
    final selectedChoices = match.match.choices!.where(
      (choice) => choice.selected,
    );

    if (selectedChoices.isEmpty) {
      return [token.toVocabUse(_ignoredUseType(match), metadata, 0)];
    }

    final isTranslation = match.isTranslationMatch;
    final correctUseType = isTranslation
        ? ConstructUseTypeEnum.corIt
        : ConstructUseTypeEnum.corIGC;
    final incorrectUseType = isTranslation
        ? ConstructUseTypeEnum.incIt
        : ConstructUseTypeEnum.incIGC;

    final numCorrectChoices = selectedChoices
        .where((choice) => choice.type.isSuggestion)
        .length;

    final numIncorrectChoices = selectedChoices.length - numCorrectChoices;

    return [
      if (numCorrectChoices > 0)
        token.toVocabUse(
          correctUseType,
          metadata,
          correctUseType.pointValue * numCorrectChoices,
        ),
      if (numIncorrectChoices > 0)
        token.toVocabUse(
          incorrectUseType,
          metadata,
          incorrectUseType.pointValue * numIncorrectChoices,
        ),
    ];
  }
}
