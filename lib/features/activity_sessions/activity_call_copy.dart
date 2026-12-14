import 'dart:convert';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merged_event.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';

/// The call copy: one ordinary voice message per learner per call, posted to
/// the activity session so the bot, the dashboard and the client read and
/// play it as they read and play any voice message there (activities-by-call
/// contract, section 3).
class ActivityCallCopy {
  ActivityCallCopy._();

  /// The marker whose presence makes a message a call copy.
  static const marker = 'pangea.activity_call';

  /// The marker's `kind` of the merged full-call copy: the call's combined
  /// recording, posted once per call beside the personal copies. A personal
  /// copy has no `kind`.
  static const mergedKind = 'merged';

  /// Whether [content] is the merged full-call copy. It carries no words: it
  /// is never counted as speech, credited or transcribed.
  static bool isMergedCopy(Map<String, dynamic> content) {
    final m = content[marker];
    return m is Map && m['kind'] == mergedKind;
  }

  /// The merged full-call copy for the session: the same media as the DM's
  /// `pangea.call_audio_merged` event [mergedEventId], nothing re-uploaded.
  static Map<String, dynamic> buildMerged({
    required String callKey,
    required int startedAtMs,
    required String mergedEventId,
    required CallAudioMergedContent merged,
  }) => {
    'msgtype': MessageTypes.Audio,
    'body': 'Full call recording',
    'url': merged.url,
    'info': {
      'mimetype': merged.mimetype,
      'size': merged.size,
      'duration': merged.durationMs,
    },
    'org.matrix.msc1767.audio': {'duration': merged.durationMs},
    marker: {
      'call_key': callKey,
      'kind': mergedKind,
      'dm_merged_event_id': mergedEventId,
      'started_at_ms': startedAtMs,
    },
  };

  /// How long the learner spoke on the call this personal copy is of, or
  /// null when the copy does not say (an older client, no timed words, or a
  /// merged or bot copy).
  static int? spokenMsOf(Map<String, dynamic> content) {
    final m = content[marker];
    if (m is! Map || isMergedCopy(content) || isSpokenInTurns(content)) {
      return null;
    }
    return CallTranscriptContent.usableSpokenMs(m['spoken_ms']);
  }

  /// The most bytes a copy's content may take. A Matrix event is capped at
  /// about 64 KB with its envelope; this leaves room for it.
  static const maxContentBytes = 56000;

  /// The outcome of a bot call's copy: its words were carried by their own
  /// turn and bot-line messages, so nothing counts them from the copy.
  static const spokenInTurns = 'spoken_in_turns';

  /// Whether [content] is a bot call's copy ([spokenInTurns]).
  static bool isSpokenInTurns(Map<String, dynamic> content) {
    final copy = content[marker];
    return copy is Map && copy['outcome'] == spokenInTurns;
  }

  /// Whether a call copy can be made from this learner's own halves in the DM.
  ///
  /// Only from what is IN the DM, never from the call pipeline in flight: the
  /// transcript is there and so is the recording, or the transcript says this
  /// device recorded nothing so no recording will come, or [audioExpired] (the
  /// pipeline keeps an unsent recording for no longer than that). A copy is
  /// never made without the transcript unless [transcriptExpired], the outer
  /// bound after which a half that never arrived is given up on.
  static bool ready({
    required Map<String, dynamic>? transcript,
    required Map<String, dynamic>? audio,
    required bool audioExpired,
    bool transcriptExpired = false,
  }) {
    if (transcript == null) return transcriptExpired;
    // An audio half this client cannot read is waited on like a missing one,
    // so the copy is never made as "unavailable" over a recording that exists.
    final recording = audio == null ? null : CallAudioContent.fromJson(audio);
    return recording != null || audioExpired || recordingNeverComes(transcript);
  }

  /// Whether this device's transcript half says it recorded nothing, so no
  /// recording of its own will follow: the microphone never opened, or
  /// another of the learner's devices was the one recording, or the audio tap
  /// failed before capturing anything.
  static bool recordingNeverComes(Map<String, dynamic> transcript) {
    final half = CallTranscriptContent.fromJson(transcript);
    if (half == null) return false;
    final accounting = half.accounting;
    return accounting.captureRefused ||
        accounting.reason == CallHalfReason.notCarrier ||
        // A tap that never attached captured nothing; one that died after
        // capturing still has a recording on its way.
        (accounting.reason == CallHalfReason.tapFailed &&
            accounting.chunksCaptured == 0);
  }

  /// The copy's `outcome`: `transcript` when there are words, otherwise why
  /// there are none, read from the half's own fields.
  static String outcomeOf(
    CallTranscriptContent? half, {
    bool hasRecording = false,
    bool recordingTruncated = false,
  }) {
    if (half == null) return recordingTruncated ? 'truncated' : 'unknown';
    if (half.segments.isNotEmpty) return 'transcript';
    final a = half.accounting;
    if (!hasRecording &&
        (a.captureRefused ||
            a.reason == CallHalfReason.notCarrier ||
            (a.reason == CallHalfReason.tapFailed && a.chunksCaptured == 0))) {
      return 'not_recorded';
    }
    if (a.chunksRefusedUnsubscribed > 0) return 'not_subscribed';
    if (a.reason == CallHalfReason.recoveredPartial) return 'recovered_partial';
    if (a.chunksLost > a.chunksRefusedUnsubscribed) return 'stt_failed';
    if (a.truncated || recordingTruncated) return 'truncated';
    // Silence only when the half states a complete capture with no gap of any
    // kind; any admitted gap is not evidence that nothing was said.
    // Discarded chunks are words another device may hold, not silence.
    if (!a.writerAdmitsGaps && a.chunksDiscarded == 0) return 'no_speech';
    return 'unknown';
  }

  /// Builds the copy's content from this learner's own DM halves.
  ///
  /// [transcript] and [audio] are the raw contents of the own halves (either
  /// may be null); [startedAtMs] is the call's start on this device's clock,
  /// which segment times are made relative to.
  static Map<String, dynamic> build({
    required String callKey,
    required int startedAtMs,
    required Map<String, dynamic>? transcript,
    required String? transcriptEventId,
    required Map<String, dynamic>? audio,
    required String? audioEventId,
    required String? deviceId,
  }) {
    final half = transcript == null
        ? null
        : CallTranscriptContent.fromJson(transcript);
    final recording = audio == null ? null : CallAudioContent.fromJson(audio);
    var segments = [
      for (final segment in half?.segments ?? const [])
        if (segment.text.trim().isNotEmpty)
          {
            'text': segment.text.trim(),
            if (segment.atMs != null)
              'at_ms': (segment.atMs! - startedAtMs) < 0
                  ? 0
                  : segment.atMs! - startedAtMs,
          },
    ];

    // The full transcript rides in `user_stt`, as on any voice message.
    var text = segments.map((s) => s['text'] as String).join(' ');
    var textCut = false;
    Map<String, dynamic> assemble() {
      final outcome = textCut
          // Not even the words alone fit in one event: the loss is stated.
          ? 'truncated'
          : text.isNotEmpty
          ? 'transcript'
          : outcomeOf(
              half,
              hasRecording: recording != null,
              recordingTruncated: recording?.truncated ?? false,
            );
      return {
        'msgtype': recording != null ? MessageTypes.Audio : MessageTypes.Text,
        'body': recording != null
            ? 'Call recording'
            : 'Call recording unavailable',
        if (recording != null) ...{
          'url': recording.url,
          'info': {
            'mimetype': recording.mimetype,
            'size': recording.size,
            'duration': recording.durationMs,
          },
          'org.matrix.msc1767.audio': {'duration': recording.durationMs},
        },
        if (text.isNotEmpty)
          MessageConstants.userStt: SpeechToTextResponseModel(
            results: [
              SpeechToTextResult(
                transcripts: [
                  Transcript(
                    text: text,
                    confidence: 100,
                    sttTokens: const [],
                    langCode: half?.langCode ?? '',
                    wordsPerHr: null,
                  ),
                ],
              ),
            ],
          ).toJson(),
        marker: {
          'call_key': callKey,
          'dm_audio_event_id': ?audioEventId,
          'dm_transcript_event_id': ?transcriptEventId,
          'device_id': ?CallTranscriptContent.usableDeviceId(deviceId),
          'started_at_ms': startedAtMs,
          'segments': segments,
          'outcome': outcome,
          // How long this learner spoke on the call, from their own half's
          // word timings; the partner's device credits it as listening.
          'spoken_ms': ?half?.spokenMs,
        },
      };
    }

    bool tooBig(Map<String, dynamic> c) =>
        utf8.encode(jsonEncode(c)).length > maxContentBytes;
    var content = assemble();
    // A very long call can carry more than one event holds. The timed
    // segments are trimmed first, keeping the full text in `user_stt`; only
    // if the text alone cannot fit is it cut at a word, and the outcome says
    // so. The full transcript stays in the DM, and any trimming is reported.
    final before = segments.length;
    var shortened = false;
    while (segments.isNotEmpty && tooBig(content)) {
      segments = segments.sublist(0, segments.length - 1);
      shortened = true;
      content = assemble();
    }
    while (text.isNotEmpty && tooBig(content)) {
      final keep = (text.length * 0.9).floor();
      final space = text.lastIndexOf(' ', keep);
      text = text.substring(0, space > 0 ? space : keep).trimRight();
      textCut = true;
      shortened = true;
      content = assemble();
    }
    if (shortened) {
      ErrorHandler.logError(
        e: StateError('A call copy was shortened to fit one event'),
        data: {
          'segments': before,
          'kept': segments.length,
          'text_cut': textCut,
        },
        level: SentryLevel.warning,
      );
    }
    return content;
  }
}

/// Adds to [analytics] the words [userId] spoke in their own call copies, for
/// the session's vocabulary and grammar count.
///
/// Never credits anything: the call's words were credited once, at its end,
/// under the session (under the DM for a call from before that), and
/// [creditedSince] reads those same uses back from this device's analytics,
/// with no request. A use anchored to one of [countedWithMessages] (the
/// session's own messages, counted with those messages) is never taken for a
/// call's. They are tied to the call
/// by identity: the DM call stamps every use it credits with the call's own
/// anchor event (the call card, or the ring that was answered), which
/// [anchorsOf] finds by the copy's call key. Only when no use carries an
/// anchor found (none found, or not the one the credit used) does it fall back
/// to time: the call's span on this device's clock plus
/// [creditGrace]. Each anchor is counted once across copies. A copy with no
/// start, or a device holding no such uses, adds nothing.
Future<void> countOwnCallCopies(
  ActivitySummaryAnalyticsModel analytics, {
  required String userId,
  required Iterable<Map<String, dynamic>> copies,
  required Future<List<OneConstructUse>> Function(DateTime since) creditedSince,
  required Future<Set<String>> Function(String callKey) anchorsOf,
  Set<String> countedWithMessages = const {},
}) async {
  final counted = <String>{...countedWithMessages};
  for (final copy in copies) {
    // A bot call's words are counted through its own turn messages, never
    // again from its copy.
    if (ActivityCallCopy.isSpokenInTurns(copy)) continue;
    // The merged full-call copy is the same call again, not more speech.
    if (ActivityCallCopy.isMergedCopy(copy)) continue;
    final marker = copy[ActivityCallCopy.marker];
    if (marker is! Map) continue;
    final startedAt = marker['started_at_ms'];
    if (startedAt is! int) continue;
    final callKey = marker['call_key'];
    final since = DateTime.fromMillisecondsSinceEpoch(startedAt);
    final until = since.add(_callLength(copy, marker) + creditGrace);
    final anchors = callKey is String && callKey.isNotEmpty
        ? await anchorsOf(callKey)
        : const <String>{};
    // Its call already counted (the same call copied twice): nothing more.
    if (anchors.any(counted.contains)) continue;
    final uses = await creditedSince(since);
    bool fresh(OneConstructUse use) =>
        use.metadata.eventId != null && !counted.contains(use.metadata.eventId);
    bool inSpan(OneConstructUse use) =>
        !use.metadata.timeStamp.isBefore(since) &&
        !use.metadata.timeStamp.isAfter(until);

    var inCall = [
      for (final use in uses)
        if (fresh(use) && anchors.contains(use.metadata.eventId)) use,
    ];
    // No anchor found, or the one found is not the event the credit used (an
    // older part of the timeline holds it): the call's time span instead.
    if (inCall.isEmpty) {
      inCall = [
        for (final use in uses)
          if (fresh(use) && inSpan(use)) use,
      ];
    }
    counted.addAll(inCall.map((use) => use.metadata.eventId!));
    if (inCall.isNotEmpty) analytics.addConstructs(userId, inCall);
  }
}

/// The time fallback's allowance after a call's end: the credit stamps its
/// uses when it runs, at hang-up, after its wait for the transcript (at most
/// 15 s, retried), so a minute covers it without reaching far past the call.
const creditGrace = Duration(minutes: 1);

/// The call's length as its copy states it: the recording's duration, or the
/// time of its last segment, whichever is longer.
Duration _callLength(Map<String, dynamic> copy, Map marker) {
  var ms = 0;
  final info = copy['info'];
  if (info is Map && info['duration'] is int) ms = info['duration'] as int;
  final segments = marker['segments'];
  if (segments is List) {
    for (final segment in segments) {
      if (segment is Map && segment['at_ms'] is int) {
        final at = segment['at_ms'] as int;
        if (at > ms) ms = at;
      }
    }
  }
  return Duration(milliseconds: ms);
}

/// Finds this device's own half of one call in a room: the event of [relType]
/// sent by [senderId] from [deviceId] for [callKey], never a peer half
/// carrying `spoken_by`. The same own-half rule as `ownCallHalfInRoom`
/// (`call_half_resume.dart`), returning the event rather than whether it is
/// there.
///
/// Null when the read finished without one; throws when the room could not be
/// read or the read stopped at its ceiling, so "not there" is never guessed.
Future<MatrixEvent?> findOwnCallHalf({
  required RelationsFetcher fetch,
  required String roomId,
  required String callKey,
  required String relType,
  required String senderId,
  required String? deviceId,
}) async {
  final device = CallTranscriptContent.usableDeviceId(deviceId);
  String? from;
  for (var page = 0; page < kMaxRelationPages; page++) {
    final result = await fetch(
      roomId: roomId,
      eventId: callKey,
      relType: relType,
      from: from,
    );
    for (final event in result.chunk) {
      if (event.type != relType || event.senderId != senderId) continue;
      final content = event.content;
      if (content['call_key'] != callKey) continue;
      if (CallTranscriptContent.usableDeviceId(content['device_id']) !=
          device) {
        continue;
      }
      if (CallTranscriptContent.usableSpokenBy(content['spoken_by']) != null) {
        continue;
      }
      return event;
    }
    from = result.nextBatch;
    if (from == null) return null;
  }
  throw StateError('Reading the room for an own call half hit its ceiling');
}
