import 'dart:convert';
import 'dart:developer';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/report_data.dart';
import 'package:fluffychat/pangea/common/utils/shared_requests.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_representation_event.dart';
import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/stt_translation_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/repo/language_detection_repo.dart';
import 'package:fluffychat/routes/chat/events/repo/language_detection_request.dart';
import 'package:fluffychat/routes/chat/events/repo/language_detection_response.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/audio_encoding_enum.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/no_transcript_exception.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_repo.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_request_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/stt_token_enrichment.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_provenance.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_repo.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_request_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_response_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_routing.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_voice_picks.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_repo.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_request_model.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_response_model.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import '../../../../features/languages/language_constants.dart';
import '../../../../pangea/common/utils/error_handler.dart';
import '../../../../widgets/matrix.dart';
import '../constants/pangea_event_types.dart';

class PangeaMessageEvent {
  late Event _event;
  final Timeline timeline;
  final bool ownMessage;

  PangeaMessageEvent({
    required Event event,
    required this.timeline,
    required this.ownMessage,
  }) {
    if (event.type != EventTypes.Message) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(
        e: Exception(
          "${event.type} should not be used to make a PangeaMessageEvent",
        ),
        data: {"event": ReportData.scrub(event.toJson())},
      );
    }
    _event = event;
  }

  //the timeline filters the edits and uses the original events
  //so this event will always be the original and the sdk getter body
  //handles getting the latest text from the aggregated events
  Event get event => _event;

  String get body => _latestEdit.body;

  String get senderId => _event.senderId;

  DateTime get originServerTs => _latestEdit.originServerTs;

  String get eventId => _latestEdit.eventId;

  Room get room => _event.room;

  bool get isAudioMessage => _event.messageType == MessageTypes.Audio;

  String? get _l2Code => MatrixState.pangeaController.userController.userL2Code;

  String? get _l1Code =>
      MatrixState.pangeaController.userController.userL1?.langCode;

  Event get _latestEdit => _event.getDisplayEvent(timeline);

  // get audio events that are related to this event
  Set<Event> get ttsEvents => _latestEdit
      .aggregatedEvents(timeline, PangeaEventTypes.textToSpeech)
      .where((element) {
        return element.content.tryGet<Map<String, dynamic>>(
              MessageConstants.transcription,
            ) !=
            null;
      })
      .toSet();

  Set<Event> get _sttTranslationEvents =>
      _latestEdit.aggregatedEvents(timeline, PangeaEventTypes.sttTranslation);

  List<RepresentationEvent> get _repEvents => _latestEdit
      .aggregatedEvents(timeline, PangeaEventTypes.representation)
      .map((e) {
        try {
          final representation = RepresentationEvent(
            event: e,
            parentMessageEvent: _latestEdit,
            timeline: timeline,
          );
          // Parsed here, once, so content that cannot be read (no language or
          // no text) is skipped below instead of throwing in every reader.
          representation.content;
          return representation;
        } catch (err, s) {
          // A malformed relation (e.g. a wrong-type event aggregated under the
          // representation relation) throws in RepresentationEvent's
          // constructor. Skip it so a single bad relation can never abort the
          // whole representation-list build and hide valid persisted tokens.
          reportMalformedRepresentation(
            err,
            s,
            reason: e.type == PangeaEventTypes.representation
                ? 'unreadable_content'
                : 'wrong_relation_type',
            representationEventId: e.eventId,
            parentEventId: _latestEdit.eventId,
          );
          return null;
        }
      })
      .whereType<RepresentationEvent>()
      .sorted((a, b) {
        if (a.event == null) return -1;
        if (b.event == null) return 1;
        return b.event!.originServerTs.compareTo(a.event!.originServerTs);
      })
      .toList();

  ChoreoRecordModel? get _embeddedChoreo {
    try {
      if (_latestEdit.content[MessageConstants.choreoRecord] == null) {
        return null;
      }
      return ChoreoRecordModel.fromJson(
        _latestEdit.content[MessageConstants.choreoRecord]
            as Map<String, dynamic>,
        originalWrittenContent,
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: ReportData.scrub(_latestEdit.content),
      );
      return null;
    }
  }

  PangeaMessageTokens? _tokensSafe(Map<String, dynamic>? content) {
    try {
      if (content == null) return null;
      return PangeaMessageTokens.fromJson(content);
    } catch (e, s) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(e: e, s: s, data: ReportData.scrub(content ?? {}));
      return null;
    }
  }

  /// The body of a message [content] without the `> <@user> …` quote the SDK
  /// sends in front of a reply's text as its fallback. Keyed on the reply
  /// RELATION (`m.relates_to.m.in_reply_to`), not the body's shape, so text
  /// that merely begins like a quote is kept whole. The pattern is the SDK's
  /// own `hideReply` crop.
  static String bodyWithoutReplyFallback(Map<String, dynamic> content) {
    final body = content['body'];
    final bodyStr = body is String ? body : '';
    final relatesTo = content['m.relates_to'];
    final isReply = relatesTo is Map && relatesTo['m.in_reply_to'] != null;
    return isReply ? bodyStr.replaceFirst(_replyFallback, '') : bodyStr;
  }

  static final RegExp _replyFallback = RegExp(
    r'^>( \*)? <[^>]+>[^\n\r]+\r?\n(> [^\n]*\r?\n)*\r?\n',
  );

  List<RepresentationEvent>? _representations;

  /// Representations this learner could not post, kept for them alone,
  /// newest first. [_representations] is reset on several paths, so they are
  /// held apart from it (#9833).
  final List<RepresentationEvent> _localRepresentations = [];

  List<RepresentationEvent> get representations {
    if (_representations != null) return _representations!;
    _representations = _localRepresentations
        .where((rep) => rep.parentMessageEvent.eventId == eventId)
        .toList();
    final related = _repEvents;
    try {
      final tokens = _tokensSafe(
        _latestEdit.content[MessageConstants.tokensSent]
            as Map<String, dynamic>?,
      );

      // If originalSent has no tokens, there is not way to generate a tokens event
      // and send it as a related event, since original sent has not eventID to set
      // as parentEventId. In this case, it's better to generate a new representation
      // with an eventID and send the related tokens event to that representation.
      // This is a rare situation, and has only been seen with some bot messages.
      if (tokens != null) {
        final lang = tokens.detections?.isNotEmpty == true
            ? tokens.detections!.first.langCode
            : null;

        final original = PangeaRepresentation(
          langCode: lang ?? LanguageKeys.unknownLanguage,
          // The tokens were computed for the text the sender typed, before
          // the SDK put a reply's quote in front of it.
          text: bodyWithoutReplyFallback(_latestEdit.content),
          originalSent: true,
          originalWritten: false,
        );

        _representations!.add(
          RepresentationEvent(
            parentMessageEvent: _latestEdit,
            content: original,
            tokens: hasUsableRepresentationTokens(tokens.tokens)
                ? tokens
                : _lateSentTokens(
                        related,
                        senderId: _latestEdit.senderId,
                        langCode: original.langCode,
                        text: original.text,
                      ) ??
                      tokens,
            choreo: _embeddedChoreo,
            timeline: timeline,
          ),
        );
      }
    } catch (err, s) {
      ErrorHandler.logError(
        e: err,
        s: s,
        data: {"event": ReportData.scrub(_latestEdit.toJson())},
      );
    }

    if (_latestEdit.content[MessageConstants.originalWritten] != null) {
      try {
        _representations!.add(
          RepresentationEvent(
            parentMessageEvent: _latestEdit,
            content: PangeaRepresentation.fromJson(
              _latestEdit.content[MessageConstants.originalWritten]
                  as Map<String, dynamic>,
            ),
            tokens: _tokensSafe(
              _latestEdit.content[MessageConstants.tokensWritten]
                  as Map<String, dynamic>?,
            ),
            timeline: timeline,
          ),
        );
      } catch (err, s) {
        ErrorHandler.logError(
          e: err,
          s: s,
          data: {"event": ReportData.scrub(_latestEdit.toJson())},
        );
      }
    }

    _representations!.addAll(related);
    return _representations!;
  }

  /// The tokens a sender posted after sending its message with an empty token
  /// list, so the message went out without waiting for them (#10012): those
  /// embedded in the newest of [related] that is the sender's own sent text,
  /// in the message's language. Embedded only, because the chat redraws a
  /// message when a representation of it arrives, and not when a tokens event
  /// under one does. [related] is newest first. An edited message reads them
  /// from its latest edit, like its other representations.
  static PangeaMessageTokens? _lateSentTokens(
    List<RepresentationEvent> related, {
    required String senderId,
    required String langCode,
    required String text,
  }) {
    for (final rep in related) {
      try {
        final content = rep.content;
        final matches =
            rep.event?.senderId == senderId &&
            content.originalSent &&
            !content.isCorrection &&
            content.text == text &&
            content.langCode.split('-').first == langCode.split('-').first;
        if (matches && hasUsableRepresentationTokens(content.tokens?.tokens)) {
          return content.tokens;
        }
      } catch (_) {
        // silent-ok: a malformed representation supplies no tokens, and an
        // older one may.
      }
    }
    return null;
  }

  RepresentationEvent? get originalSent => representations.firstWhereOrNull(
    (element) => element.content.originalSent,
  );

  /// The newest correction representation with usable tokens, if any.
  /// Corrections without usable tokens are ignored, so a partial or malformed
  /// correction can never override a token-rich original.
  RepresentationEvent? get _sentCorrection =>
      representations.firstWhereOrNull(_isUsableCorrection);

  /// A malformed related representation must be treated as absent, never throw
  /// out of the display path.
  static bool _isUsableCorrection(RepresentationEvent rep) {
    try {
      return rep.content.isCorrection &&
          hasUsableRepresentationTokens(rep.tokens);
    } catch (e, s) {
      reportMalformedRepresentation(
        e,
        s,
        reason: 'unreadable_correction',
        representationEventId: rep.event?.eventId,
        parentEventId: rep.parentMessageEvent.eventId,
      );
      return false;
    }
  }

  /// Reports a related representation that could not be read. The display
  /// path treats it as absent, so this report is the only record of it. It
  /// runs on every build of every message, so each [reason] reports once per
  /// session, with ids only: a representation holds the learner's words.
  @visibleForTesting
  static void reportMalformedRepresentation(
    Object e,
    StackTrace s, {
    required String reason,
    required String? representationEventId,
    required String? parentEventId,
  }) {
    ErrorHandler.logErrorOnce(
      key: '$malformedRepresentationKeyPrefix$reason',
      e: malformedRepresentationError(reason),
      s: s,
      data: {
        'reason': reason,
        'errorType': e.runtimeType.toString(),
        'representationEventId': representationEventId,
        'parentEventId': parentEventId,
      },
    );
  }

  /// What [reportMalformedRepresentation] sends in place of the parse error.
  /// The parse error itself is never sent: a [FormatException] quotes its
  /// source, and the source is the learner's text.
  @visibleForTesting
  static Exception malformedRepresentationError(String reason) =>
      Exception('Unreadable related representation: $reason');

  /// The [ErrorHandler.logErrorOnce] key prefix for an unreadable
  /// representation; the reason code follows it.
  static const malformedRepresentationKeyPrefix = 'malformed-representation:';

  /// The sent representation with any correction applied. Language-identity
  /// and interactive-token consumers read this; provenance, choreo, and
  /// analytics consumers keep reading [originalSent] — a correction never
  /// rewrites what the sender actually produced.
  RepresentationEvent? get correctedSent => _sentCorrection ?? originalSent;

  /// Vocab + morph construct uses the sender actually produced in this
  /// message — the single source for analytics and used-vocab tracking.
  /// Typed messages read the sent representation's tokens; voice messages
  /// read the embedded STT transcript. Both yield the same [OneConstructUse]
  /// shape (spoken words score as `pvm`), so callers don't special-case audio
  /// (issue #7659).
  List<OneConstructUse>? get constructUses => isAudioMessage
      // A TOKEN consumer: analytics needs the tokens, so prefer a token-rich
      // representation over the provisional empty-token embed a decoupled send
      // leaves behind (D5).
      ? getSpeechToTextLocal(preferTokens: true)?.constructs(room.id, eventId)
      : originalSent?.vocabAndMorphUses;

  /// The tokens of what the sender sent — the transcript's for an audio
  /// message, the original text's otherwise; what [constructUses] derives
  /// from. Null until the tokens exist.
  List<PangeaToken>? get sentTokens {
    if (!isAudioMessage) return originalSent?.tokens;
    final stt = getSpeechToTextLocal(preferTokens: true);
    if (stt == null || stt.results.isEmpty) return null;
    return stt.transcript.sttTokens.map((t) => t.token).toList();
  }

  RepresentationEvent? get originalWritten => representations.firstWhereOrNull(
    (element) => element.content.originalWritten,
  );

  String get originalWrittenContent {
    String? written = originalSent?.content.text;
    if (originalWritten != null && !originalWritten!.content.originalSent) {
      written = originalWritten!.text;
    } else if (originalSent?.choreo != null) {
      written = originalSent!.choreo!.originalText;
    }

    return written ?? body;
  }

  String get messageDisplayLangCode {
    if (isAudioMessage) {
      final stt = getSpeechToTextLocal();
      if (stt == null) return LanguageKeys.unknownLanguage;
      return stt.langCode;
    }

    return correctedSent?.langCode ?? LanguageKeys.unknownLanguage;
  }

  RepresentationEvent? get messageDisplayRepresentation =>
      _representationByLanguage(messageDisplayLangCode, preferCorrection: true);

  /// Gets the message display text for the current language code.
  /// If the message display text is not available for the current language code,
  /// it returns the message body.
  String get messageDisplayText =>
      messageDisplayRepresentation?.text ?? _latestEdit.body;

  TextDirection get textDirection =>
      LanguageConstants.rtlLanguageCodes.contains(messageDisplayLangCode)
      ? TextDirection.rtl
      : TextDirection.ltr;

  void updateLatestEdit() {
    _representations = null;
  }

  RepresentationEvent? _representationByLanguage(
    String langCode, {
    bool Function(RepresentationEvent)? filter,
    bool preferCorrection = false,
  }) => pickRepresentationByLanguage(
    representations,
    langCode,
    filter: filter,
    preferCorrection: preferCorrection,
  );

  /// The first of [representations] matching [langCode]. With
  /// [preferCorrection], a token-rich correction among the matches beats the
  /// embedded original — [representations] lists embeds first, then related
  /// events newest-first, so the first matching correction is the newest one.
  /// A correction in a DIFFERENT language never hijacks a match, and a
  /// correction without usable tokens is ignored. Pure -> unit-testable.
  @visibleForTesting
  static RepresentationEvent? pickRepresentationByLanguage(
    List<RepresentationEvent> representations,
    String langCode, {
    bool Function(RepresentationEvent)? filter,
    bool preferCorrection = false,
  }) {
    final matches = representations.where(
      (element) =>
          element.langCode.split("-")[0] == langCode.split("-")[0] &&
          (filter?.call(element) ?? true),
    );

    if (preferCorrection) {
      final correction = matches.firstWhereOrNull(
        (element) =>
            element.content.isCorrection &&
            hasUsableRepresentationTokens(element.tokens),
      );
      if (correction != null) return correction;
    }

    return matches.firstOrNull;
  }

  /// The newest representation carrying a `speechToText` payload. When
  /// [preferTokens] is set, a token-rich representation (usable transcript AND
  /// non-empty tokens) is preferred over an earlier text-only one, so token
  /// consumers surface the attached tokens instead of the provisional empty
  /// embed; without it the first STT representation (reps are newest-first)
  /// wins, matching the R0 behaviour.
  RepresentationEvent? _speechToTextRepresentation({
    bool preferTokens = false,
    SpeechToTextResponseModel? matchEmbed,
  }) {
    // The persisted STT representations, NEWEST-first, paired with their
    // payload (`representations` is already sorted newest-first). Reading a
    // malformed rep can THROW; a bad rep is treated as absent and skipped so it
    // can never hide the valid persisted tokens or force a network repair.
    final sttReps = <(RepresentationEvent, SpeechToTextResponseModel)>[];
    for (final rep in representations) {
      try {
        final stt = rep.content.speechToText;
        if (stt != null) sttReps.add((rep, stt));
      } catch (e, s) {
        // Malformed representation -> treat as absent; continue the scan.
        reportMalformedRepresentation(
          e,
          s,
          reason: 'unreadable_stt',
          representationEventId: rep.event?.eventId,
          parentEventId: rep.parentMessageEvent.eventId,
        );
      }
    }
    if (sttReps.isEmpty) return null;

    if (preferTokens) {
      // Trust a token-rich rep ONLY when it matches the CURRENT authoritative
      // transcript, so an OLDER token-rich rep never beats a NEWER text-only rep
      // (stale utterance). Computed FRESH from live reps -- no cache.
      final chosen = pickTokenRichRepStt(
        sttReps.map((p) => p.$2).toList(),
        matchEmbed,
      );
      if (chosen != null) {
        return sttReps.firstWhereOrNull((p) => identical(p.$2, chosen))?.$1;
      }
    }
    // Fall back to the newest STT representation (text-only if that is newest).
    return sttReps.first.$1;
  }

  /// From the persisted STT representation payloads [repStts] (NEWEST-first),
  /// picks the token-rich one that matches the CURRENT authoritative transcript:
  /// [embed] if it has a usable transcript, ELSE the newest rep's transcript.
  /// So an OLDER token-rich rep can never beat a NEWER text-only rep (a stale
  /// utterance): (a) newest rep token-rich -> matches itself -> returned;
  /// (b) newest text-only + older token-rich SAME utterance -> matches ->
  /// returned (tokens); (c) newest text-only + older token-rich DIFFERENT
  /// utterance -> no match -> null (caller falls back to the newest text-only
  /// rep). With no authoritative transcript anywhere, any token-rich rep is
  /// acceptable (nothing to diverge from). Computed FRESH each read from live
  /// reps -- no cache, no static/parallel state. Pure -> unit-testable.
  @visibleForTesting
  static SpeechToTextResponseModel? pickTokenRichRepStt(
    List<SpeechToTextResponseModel> repStts,
    SpeechToTextResponseModel? embed,
  ) {
    final authoritative = (embed != null && embed.hasUsableTranscript)
        ? embed
        : repStts.firstWhereOrNull((s) => s.hasUsableTranscript);
    return repStts.firstWhereOrNull((stt) {
      if (!stt.hasUsableTranscript || !stt.hasUsableTokens) return false;
      return authoritative == null || sttTranscriptsMatch(authoritative, stt);
    });
  }

  /// Whether two STT responses describe the SAME utterance: identical usable
  /// transcript text and the same short language code. Used to gate whether a
  /// token-rich representation may replace the provisional embed's tokens, so a
  /// stale/foreign representation can never contaminate display or analytics.
  @visibleForTesting
  static bool sttTranscriptsMatch(
    SpeechToTextResponseModel a,
    SpeechToTextResponseModel b,
  ) {
    if (!a.hasUsableTranscript || !b.hasUsableTranscript) return false;
    return a.transcript.text == b.transcript.text &&
        a.langCode.split('-').first == b.langCode.split('-').first;
  }

  Event? _getTextToSpeechLocal(String langCode, String text, String? voice) {
    for (final audio in ttsEvents) {
      final dataMap = audio.content.tryGetMap(MessageConstants.transcription);
      if (dataMap == null || !dataMap.containsKey(ModelKey.tokens)) continue;

      try {
        final PangeaAudioEventData audioData = PangeaAudioEventData.fromJson(
          dataMap as dynamic,
        );

        if (audioData.langCode == langCode &&
            audioData.text == text &&
            audioData.voice == voice) {
          return audio;
        }
      } catch (e, s) {
        debugger(when: kDebugMode);
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {"event": ReportData.scrub(audio.toJson())},
        );
      }
    }
    return null;
  }

  /// Selects the usable STT for an audio message. Prefers a non-empty
  /// embedded transcript; an empty (exhausted-fallback) or unparseable embed
  /// must fall through to a representation the bot may have re-transcribed
  /// later, rather than short-circuiting to null. Mirrors the bot's
  /// `_is_valid_stt_response` fall-through gate (get_audio_stt.py).
  /// [representation] is a thunk, evaluated ONLY when the embed is not usable,
  /// so a valid embed returns without touching a (possibly malformed)
  /// representation. Usability is the full [hasUsableTranscript] gate, not just
  /// non-empty results: a nested-empty response is parseable but would crash
  /// `.transcript`/`.langCode`, so it must fall through, not be selected.
  /// [preferTokens] (default false) is byte-identical to R0: the first
  /// text-usable source wins (embed before representation) and the
  /// representation thunk is never evaluated when the embed is usable. When set,
  /// a token-rich source (usable transcript AND non-empty tokens) is preferred
  /// -- so a token consumer surfaces the attached tokens rather than the
  /// provisional empty-token embed a decoupled send leaves -- falling back to
  /// any text-usable source (embed first) and never returning null while a
  /// text-usable embed exists (D5).
  @visibleForTesting
  static SpeechToTextResponseModel? selectUsableStt({
    required SpeechToTextResponseModel? embedded,
    required SpeechToTextResponseModel? Function() representation,
    bool preferTokens = false,
  }) {
    final embedUsable = embedded != null && embedded.hasUsableTranscript;
    // Fast path: a usable embed wins unless we need tokens it lacks. In the
    // default mode this returns before the representation thunk is touched.
    if (embedUsable && (!preferTokens || embedded.hasUsableTokens)) {
      return embedded;
    }
    final rep = representation();
    final repUsable = rep != null && rep.hasUsableTranscript;
    if (preferTokens) {
      // Only prefer a token-rich rep that MATCHES the provisional embed's
      // transcript (text + language); a stale/foreign rep must not replace the
      // embed's trusted content. With no usable embed, any token-rich rep wins.
      if (repUsable &&
          rep.hasUsableTokens &&
          (!embedUsable || sttTranscriptsMatch(embedded, rep))) {
        return rep;
      }
      if (embedUsable) return embedded;
      return repUsable ? rep : null;
    }
    return repUsable ? rep : null;
  }

  SpeechToTextResponseModel? getSpeechToTextLocal({bool preferTokens = false}) {
    // Check for STT embedded directly in the audio event content
    // (user-sent audio embeds under userStt, bot-sent audio under botTranscription)
    final rawEmbeddedStt =
        event.content.tryGetMap(MessageConstants.userStt) ??
        event.content.tryGetMap(MessageConstants.botTranscription);

    SpeechToTextResponseModel? embedded;
    if (rawEmbeddedStt != null) {
      try {
        embedded = SpeechToTextResponseModel.fromJson(
          Map<String, dynamic>.from(rawEmbeddedStt),
        );
      } catch (err, s) {
        // A parse error on the embed is not fatal: fall through to a
        // representation that may hold a valid transcript.
        ErrorHandler.logError(
          e: err,
          s: s,
          data: {"event": ReportData.scrub(_event.toJson())},
        );
      }
    }

    return selectUsableStt(
      embedded: embedded,
      preferTokens: preferTokens,
      // Lazy + guarded: only read when the embed is not usable (or lacks tokens
      // a token consumer needs), and a malformed related representation must not
      // throw (it is logged and treated as absent), so a usable embed is never
      // blocked by a broken representation. A token-rich representation is only
      // trusted when its transcript matches the embed (persisted-data guard).
      representation: () {
        try {
          return _speechToTextRepresentation(
            preferTokens: preferTokens,
            matchEmbed: embedded,
          )?.content.speechToText;
        } catch (err, s) {
          ErrorHandler.logError(
            e: err,
            s: s,
            data: {"event": ReportData.scrub(_event.toJson())},
          );
          return null;
        }
      },
    );
  }

  /// D9 provenance reader: whether this voice message's `user_stt` embed was
  /// learner-edited (`edited == true`). The orange-triangle flag
  /// ([TranscriptEditedFlag]) keys off this. Reads the raw embed map (not a full
  /// [SpeechToTextResponseModel] parse) so a minimal `{edited: true}` embed still
  /// reads, and fails closed to `false` on any absent/malformed provenance.
  /// Wave 5 WRITES the [SttProvenanceKeys] onto the `user_stt` embed at send.
  bool get isTranscriptEdited {
    final raw = event.content.tryGetMap(MessageConstants.userStt);
    return sttTranscriptEditedFromUserStt(
      raw == null ? null : Map<String, dynamic>.from(raw),
    );
  }

  /// D10: the (original ASR, sent transcript) pair for the tappable edit-diff on
  /// a learner-edited voice message, or null when this message is not an edited
  /// streamed send. Reads the same `user_stt` embed the orange flag keys off.
  SttDiffPair? get sttDiffPair {
    final raw = event.content.tryGetMap(MessageConstants.userStt);
    return sttDiffPairFromUserStt(
      raw == null ? null : Map<String, dynamic>.from(raw),
    );
  }

  SttTranslationModel? _getSttTranslationLocal(String langCode) {
    final events = _sttTranslationEvents;
    final List<SttTranslationModel> translations = [];
    for (final event in events) {
      try {
        final translation = SttTranslationModel.fromJson(event.content);
        translations.add(translation);
      } catch (e) {
        Sentry.addBreadcrumb(
          Breadcrumb(
            message: "Failed to parse STT translation",
            data: {
              "eventID": event.eventId,
              "content": ReportData.scrub(event.content),
              "error": e.toString(),
            },
          ),
        );
      }
    }

    return translations.firstWhereOrNull(
      (t) => PLanguageStore.sameWrittenLanguage(t.langCode, langCode),
    );
  }

  // Shared across instances: each practice exercise on a message makes its own.
  static final _audioRequests = SharedRequests<PangeaAudioFile>();
  static final _l1TranslationRequests =
      SharedRequests<FullTextTranslationResponseModel>();

  static final _relatedEventRequests = SharedRequests<List<MatrixEvent>>();

  Future<void>? _olderRelatedEvents;

  /// Adds what the server has attached to this message, such as its saved
  /// audio and translations, to [timeline]. Needed only for a message older
  /// than the loaded events, as in practice.
  Future<void> _loadOlderRelatedEvents() async {
    final id = eventId;
    if (timeline.events.any((e) => e.eventId == id)) return;
    await (_olderRelatedEvents ??= _fetchRelatedEvents(id));
  }

  Future<void> _fetchRelatedEvents(String id) async {
    try {
      final related = await _relatedEventRequests.run(
        '${room.id} $id',
        (_) async => (await room.client.getRelatingEvents(
          room.id,
          id,
          // The server's default is 5. The newest come first.
          limit: 100,
        )).chunk,
      );
      for (final matrixEvent in related) {
        final event = Event.fromMatrixEvent(matrixEvent, room);
        // An exercise has already picked its words from this version, so its
        // audio and translation must not switch to an edit's.
        if (event.relationshipType == RelationshipTypes.edit) continue;
        timeline.addAggregatedEvent(event);
        _representations = null;
      }
    } catch (e, s) {
      // The caller makes a new copy, as it does when none is saved.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': room.id, 'eventId': id},
      );
    }
  }

  Future<PangeaAudioFile> requestTextToSpeech(String langCode) async {
    // Saved audio is kept per accent: a learner whose target language is a
    // regional version (es-MX), or who is in an activity set in a country
    // with one, finds and saves audio in that accent instead of reusing
    // another member's (#10025). The text still comes from [langCode]'s
    // representation. A server voice the learner picked gets audio of its
    // own too; a device voice the learner picked does not play here, where
    // the audio comes from the server so each word can be highlighted.
    final playback = TtsVoicePicks.forPlayback(
      langCode,
      activityCountry: room.activityPlan?.country,
      hasDeviceVoice: TtsController.hasDeviceVoice,
    );
    final audioLangCode = playback.langCode;
    final voice = playback.pick.serverVoice;
    if (_getTextToSpeechLocal(audioLangCode, messageDisplayText, voice) ==
        null) {
      await _loadOlderRelatedEvents();
    }
    return _audioRequests.run(
      '$eventId $audioLangCode $voice',
      (saving) => _requestTextToSpeech(langCode, audioLangCode, voice, saving),
    );
  }

  Future<PangeaAudioFile> _requestTextToSpeech(
    String langCode,
    String audioLangCode,
    String? voice,
    void Function(Future<void>) saving,
  ) async {
    final local = _getTextToSpeechLocal(
      audioLangCode,
      messageDisplayText,
      voice,
    );
    if (local != null) {
      final file = await local.getPangeaAudioFile();
      if (file != null) return file;
    }

    // Read together, before the wait: an edit that arrives meanwhile must not
    // get this text's audio.
    final parentEventId = eventId;
    final rep = _representationByLanguage(langCode);
    final text = rep?.text ?? body;
    final tokensResp = await rep?.requestTokens();
    final request = TextToSpeechRequestModel(
      text: text,
      tokens: tokensResp?.result?.map((t) => t.text).toList() ?? [],
      langCode: audioLangCode,
      userL1: _l1Code ?? LanguageKeys.unknownLanguage,
      userL2: TtsRouting.requestTargetLanguage(
        audioLangCode,
        targetLanguage: _l2Code,
      ),
      voice: voice,
    );

    final result = await TextToSpeechRepo.instance.get(request);

    // Rethrow the repo's typed failure rather than wrapping it: the wrapper
    // erased the type, so UnsubscribedException stopped reading as control flow
    // and every cause arrived in Sentry as `Instance of '...'` (#8375).
    if (result.isError) {
      Error.throwWithStackTrace(
        result.asError!.error,
        result.asError!.stackTrace,
      );
    }

    final response = result.result!;
    final audioBytes = base64.decode(response.audioContent);
    final fileName =
        "audio_for_${_event.eventId}_$audioLangCode${voice == null ? '' : '_$voice'}.${response.fileExtension}";

    final file = PangeaAudioFile(
      bytes: audioBytes,
      name: fileName,
      mimeType: response.mimeType,
      duration: response.durationMillis,
      waveform: response.waveform,
      tokens: response.ttsTokens,
    );

    // Shared with the room only where the learner may post (#9833).
    if (!room.canSendDefaultMessages) return file;
    saving(
      room.sendFileEvent(
        file,
        extraContent: {
          'info': {
            ...file.info,
            MessageConstants.duration: response.durationMillis,
          },
          'org.matrix.msc3245.voice': {},
          'org.matrix.msc1767.audio': {
            MessageConstants.duration: response.durationMillis,
            'waveform': response.waveform,
          },
          MessageConstants.transcription: response
              .toPangeaAudioEventData(text, audioLangCode, voice: voice)
              .toJson(),
          "m.relates_to": {
            "rel_type": PangeaEventTypes.textToSpeech,
            // The latest edit, where [ttsEvents] looks for it.
            "event_id": parentEventId,
          },
        },
      ),
    );

    return file;
  }

  /// Test seam: the single tokenize step used by the display-only token repair
  /// in [requestSpeechToText]. Overridable so a caller-level test can assert
  /// WHETHER the tokenizer is reached (e.g. that [requestSttTranslation] never
  /// tokenizes) without hitting the network. Defaults to the real helper.
  @visibleForTesting
  static Future<SpeechToTextResponseModel> Function(
    SpeechToTextResponseModel base,
    SttLangSnapshot snapshot,
  )
  enrichSttHook = enrichSttWithTokens;

  /// Snapshots the tokenizer inputs from THIS audio event (see [SttLangSnapshot]
  /// -- lang from the transcript, `sender_l1` from the event's `speaker_l1`), so
  /// a token repair uses the message's own language, not the reader's settings.
  SttLangSnapshot _sttLangSnapshot(SpeechToTextResponseModel baseStt) =>
      SttLangSnapshot.fromBaseStt(
        baseStt,
        speakerL1: _event.content.tryGet<String>('speaker_l1'),
      );

  /// Languages for a FROM-SCRATCH re-ASR (no embed to snapshot): prefer the
  /// event's own embedded sender languages so a later READER language change can
  /// never bypass the message's snapshot; fall back to the passed reader
  /// languages only when the event carries none. Pure + testable.
  @visibleForTesting
  static ({String userL1, String userL2}) reAsrLanguages({
    required String? eventSpeakerL1,
    required String? eventSpeakerL2,
    required String fallbackL1,
    required String fallbackL2,
  }) => (
    userL1: eventSpeakerL1 ?? fallbackL1,
    userL2: eventSpeakerL2 ?? fallbackL2,
  );

  /// [requireTokens] turns this into the shared TOKEN-REPAIR primitive (display
  /// only -- it never records analytics). Only when the caller requires tokens
  /// AND the local embed lacks them does it tokenize the embedded text, attach
  /// the `pangea.representation` best-effort, and return the token-rich result.
  /// The toolbar loader passes `requireTokens: true`; text-only callers
  /// (e.g. [requestSttTranslation]) leave the default `false` so a usable
  /// token-less embed is served fast, never dragged through the tokenizer.
  /// [allowNoResults] returns a transcription with no results, the
  /// choreographer's answer to silence, instead of throwing.
  Future<SpeechToTextResponseModel> requestSpeechToText(
    String l1Code,
    String l2Code, {
    bool requireTokens = false,
    bool allowNoResults = false,
  }) async {
    if (!isAudioMessage) {
      throw 'Calling getSpeechToText on non-audio message';
    }
    // A bot call's recording: its words are already in the session as turn
    // and bot-line messages (and in its own copy), so it is never sent for
    // transcription.
    if (ActivityCallCopy.isSpokenInTurns(_event.content)) {
      return SpeechToTextResponseModel(results: const []);
    }
    // A call's merged full-call recording: its words are in the learners'
    // own copies, so it is never sent for transcription.
    if (ActivityCallCopy.isMergedCopy(_event.content)) {
      return SpeechToTextResponseModel(results: const []);
    }

    final speechToTextLocal = getSpeechToTextLocal(preferTokens: requireTokens);
    if (speechToTextLocal != null) {
      return repairSttTokens(
        local: speechToTextLocal,
        requireTokens: requireTokens,
        snapshot: _sttLangSnapshot(speechToTextLocal),
        enrich: enrichSttHook,
        attach: (rich) => attachSttRepresentation(
          send: room.sendPangeaEvent,
          parentEventId: eventId,
          richStt: rich,
        ),
      );
    }

    final matrixFile = await _event.downloadAndDecryptAttachment();
    // Event-sourced languages: prefer the message's own speaker_l1/l2 over the
    // reader's live settings, so a language change never bypasses the snapshot.
    final reAsrLangs = reAsrLanguages(
      eventSpeakerL1: _event.content.tryGet<String>('speaker_l1'),
      eventSpeakerL2: _event.content.tryGet<String>('speaker_l2'),
      fallbackL1: l1Code,
      fallbackL2: l2Code,
    );
    final result = await SpeechToTextRepo.instance.get(
      SpeechToTextRequestModel(
        audioContent: matrixFile.bytes,
        audioEvent: _event,
        config: SpeechToTextAudioConfigModel(
          encoding: mimeTypeToAudioEncoding(matrixFile.mimeType),
          sampleRateHertz: 22050,
          userL1: reAsrLangs.userL1,
          userL2: reAsrLangs.userL2,
        ),
      ),
    );

    if (result.error != null) {
      throw result.error!;
    }

    final stt = result.result!;
    if (stt.results.isEmpty) {
      if (allowNoResults) return stt;
      // Exhausted-fallback: fromJson no longer throws for `results: []`
      // (R0-2), but this on-demand request has nothing usable to hand back.
      // Throw here so the existing AsyncLoader/AsyncError "transcription
      // failed" UX (select_mode_controller.dart, overlay_message.dart) keeps
      // working instead of receiving an empty model it doesn't guard for.
      throw NoTranscriptException();
    }

    _sendSttRepresentationEvent(stt);
    return stt;
  }

  /// Translates the transcript into [langCode], the reader's full L1 code.
  /// [l1Code] and [l2Code] are only the transcription's language hints.
  /// Empty when the recording has no words: there is nothing to translate, and
  /// the choreographer answers an empty text with a 500.
  Future<String> requestSttTranslation({
    required String langCode,
    required String l1Code,
    required String l2Code,
  }) async {
    // First try to access the local translation event via a representation event
    final local = _getSttTranslationLocal(langCode);
    if (local != null) return local.translation;

    final stt = await requestSpeechToText(l1Code, l2Code, allowNoResults: true);
    if (!stt.hasUsableTranscript) return '';

    final res = await FullTextTranslationRepo.instance.get(
      FullTextTranslationRequestModel(
        text: stt.transcript.text,
        tgtLang: langCode,
        userL2: l2Code,
        userL1: langCode,
      ),
    );

    if (res.isError) {
      throw res.error!;
    }

    final translation = SttTranslationModel(
      translation: res.result!.bestTranslation,
      langCode: langCode,
    );

    _sendSttTranslationEvent(sttTranslation: translation);
    return translation.translation;
  }

  /// Gets tokens for the toolbar: for [messageDisplayRepresentation], or for
  /// a new representation in the message's detected language when it has none.
  /// Any it gets can be read from [messageDisplayRepresentation] once it ends.
  /// Null when no representation could be made.
  Future<Result<List<PangeaToken>>?> requestDisplayTokens() async {
    var representation = messageDisplayRepresentation;
    if (representation == null) {
      final created = await _requestRepresentationByDetectedLanguage();
      // A rebuild while the representation was being made re-caches the list
      // without it, so drop that list before looking again.
      _representations = null;
      representation = messageDisplayRepresentation ?? created;
    }
    return representation?.requestTokens();
  }

  Future<RepresentationEvent?>
  _requestRepresentationByDetectedLanguage() async {
    LanguageDetectionResponse? resp;
    final result = await LanguageDetectionRepo.instance.get(
      LanguageDetectionRequest(
        text: _latestEdit.body,
        senderl1: _l1Code,
        senderl2: _l2Code,
      ),
    );

    if (result.isError) return null;
    resp = result.result!;

    final langCode = resp.detections.firstOrNull?.langCode;
    if (langCode == null) return null;
    if (langCode == correctedSent?.langCode) return correctedSent;

    final res = await _requestRepresentation(
      correctedSent?.content.text ?? _latestEdit.body,
      langCode,
      correctedSent?.langCode ?? LanguageKeys.unknownLanguage,
      originalSent: originalSent == null,
    );

    if (res.isError) return null;
    return _saveRepresentation(res.result!);
  }

  /// A request with [feedback] asks for a new translation, so it is not shared.
  Future<FullTextTranslationResponseModel> requestTranslationByL1({
    List<LLMFeedbackModel<FullTextTranslationResponseModel>>? feedback,
  }) async {
    if (feedback != null) return _requestTranslationByL1(feedback: feedback);
    if (_savedL1Translation == null) await _loadOlderRelatedEvents();
    return _l1TranslationRequests.run(
      '$eventId $_l1Code',
      (saving) => _requestTranslationByL1(saving: saving),
    );
  }

  RepresentationEvent? get _savedL1Translation {
    final l1Code = _l1Code;
    if (l1Code == null) return null;
    // The cached list may lack a translation saved through another instance.
    // It stays, because it can hold tokens kept only on this device.
    final known = [...representations, ..._repEvents];
    // If the message went through translation, get the non-original l1 rep,
    // since originalWritten could contain some l2 words
    // (https://github.com/pangeachat/client/issues/3591).
    final includedIT =
        originalSent?.choreo?.endedWithIT(originalSent!.text) == true;
    return pickRepresentationByLanguage(
      known,
      l1Code,
      // A same-base rep in another script (zh for a zh-TW reader) is not L1.
      filter: (rep) =>
          !(includedIT && rep.content.originalWritten) &&
          PLanguageStore.sameWrittenLanguage(rep.langCode, l1Code),
    );
  }

  Future<FullTextTranslationResponseModel> _requestTranslationByL1({
    List<LLMFeedbackModel<FullTextTranslationResponseModel>>? feedback,
    void Function(Future<void>)? saving,
  }) async {
    if (_l1Code == null || _l2Code == null) {
      throw Exception("Missing language codes");
    }

    if (feedback == null) {
      final rep = _savedL1Translation;
      if (rep != null) {
        return FullTextTranslationResponseModel(
          translation: rep.text,
          translations: [rep.text],
          source: messageDisplayLangCode,
        );
      }
    }

    final includedIT =
        originalSent?.choreo?.endedWithIT(originalSent!.text) == true;

    // srcLang is language identity, so a correction wins; the includedIT
    // checks above are send-time process history and stay on originalSent.
    final String srcLang = includedIT
        ? (originalWritten?.langCode ?? _l1Code!)
        : (correctedSent?.langCode ?? _l2Code!);

    // Read with the text, before the wait: an edit that arrives meanwhile must
    // not get this text's translation.
    final parent = _latestEdit;
    final text = includedIT ? originalWrittenContent : messageDisplayText;
    final resp = await FullTextTranslationRepo.instance.get(
      FullTextTranslationRequestModel(
        text: text,
        srcLang: srcLang,
        tgtLang: _l1Code!,
        userL2:
            MatrixState.pangeaController.userController.userL2Code ??
            LanguageKeys.unknownLanguage,
        userL1: _l1Code!,
        feedback: feedback,
      ),
    );

    if (resp.isError) throw resp.error!;
    final save = _saveRepresentation(
      PangeaRepresentation(
        langCode: _l1Code!,
        text: resp.result!.bestTranslation,
        originalSent: false,
        originalWritten: false,
      ),
      parent: parent,
    );
    saving?.call(save);
    return resp.result!;
  }

  Future<Result<PangeaRepresentation>> _requestRepresentation(
    String text,
    String targetLang,
    String sourceLang, {
    bool originalSent = false,
    List<LLMFeedbackModel<FullTextTranslationResponseModel>>? feedback,
  }) async {
    _representations = null;

    final res = await FullTextTranslationRepo.instance.get(
      FullTextTranslationRequestModel(
        text: text,
        srcLang: sourceLang,
        tgtLang: targetLang,
        userL2: _l2Code ?? LanguageKeys.unknownLanguage,
        userL1: _l1Code ?? LanguageKeys.unknownLanguage,
        feedback: feedback,
      ),
    );

    return res.isError
        ? Result.error(res.error!)
        : Result.value(
            PangeaRepresentation(
              langCode: targetLang,
              text: res.result!.bestTranslation,
              originalSent: originalSent,
              originalWritten: false,
            ),
          );
  }

  /// Persists a token-info-feedback correction ([tokensSent]) as an atomic
  /// correction representation: a child `pangea.representation` event with
  /// the corrected tokens embedded in its content. Not an `m.replace` edit —
  /// a third party cannot edit someone else's message (the read path discards
  /// such edits, spec-correctly), but anyone may relate a correction event,
  /// so this works on received messages too.
  Future<RepresentationEvent?> sendTokenCorrection(
    String fullText,
    PangeaMessageTokens tokensSent,
  ) async {
    final representation = buildTokenCorrection(
      fullText: fullText,
      tokensSent: tokensSent,
      fallbackLangCode: correctedSent?.langCode,
    );

    _representations = null;
    return _saveRepresentation(representation);
  }

  /// Pure builder behind [sendTokenCorrection]: the correction's language
  /// comes from its own detections (where the feedback flow records a
  /// language update), falling back to [fallbackLangCode] — the current sent
  /// representation's language. Pure -> unit-testable.
  @visibleForTesting
  static PangeaRepresentation buildTokenCorrection({
    required String fullText,
    required PangeaMessageTokens tokensSent,
    String? fallbackLangCode,
  }) => PangeaRepresentation(
    langCode:
        tokensSent.detections?.firstOrNull?.langCode ??
        fallbackLangCode ??
        LanguageKeys.unknownLanguage,
    text: fullText,
    originalSent: false,
    originalWritten: false,
    isCorrection: true,
    tokens: tokensSent,
  );

  /// Posts [representation] for everyone in the room. Where the learner may not
  /// post one, as in a course's Announcements chat, it is kept for them alone.
  /// [parent] is the version of the message it was made from, by default the
  /// latest.
  Future<RepresentationEvent?> _saveRepresentation(
    PangeaRepresentation representation, {
    Event? parent,
  }) async {
    parent ??= _latestEdit;
    // A request that started before sign-out can return after it. The
    // permission read needs the user ID, which sign-out clears (CLIENT-FAV),
    // and a signed-out account has no chat to save a translation in.
    if (!room.client.isLogged()) return null;
    if (!room.canSendEvent(PangeaEventTypes.representation)) {
      final local = RepresentationEvent(
        parentMessageEvent: parent,
        content: representation,
        timeline: timeline,
      );
      _localRepresentations.insert(0, local);
      if (_representations != null && parent.eventId == eventId) {
        _representations = [local, ..._representations!];
      }
      return local;
    }

    final event = await room.sendPangeaEvent(
      content: representation.toJson(),
      parentEventId: parent.eventId,
      type: PangeaEventTypes.representation,
    );
    if (event == null) return null;
    // After a jump to an older message, the timeline takes in no new events.
    timeline.addAggregatedEvent(event);
    return RepresentationEvent(
      event: event,
      parentMessageEvent: parent,
      timeline: timeline,
    );
  }

  Future<Event?> _sendSttRepresentationEvent(
    SpeechToTextResponseModel stt,
  ) async {
    final representation = PangeaRepresentation(
      langCode: stt.langCode,
      text: stt.transcript.text,
      originalSent: false,
      originalWritten: false,
      speechToText: stt,
    );

    _representations = null;
    return room.sendPangeaEvent(
      content: representation.toJson(),
      parentEventId: _latestEdit.eventId,
      type: PangeaEventTypes.representation,
    );
  }

  Future<Event?> _sendSttTranslationEvent({
    required SttTranslationModel sttTranslation,
  }) => room.sendPangeaEvent(
    content: sttTranslation.toJson(),
    parentEventId: _latestEdit.eventId,
    type: PangeaEventTypes.sttTranslation,
  );
}
