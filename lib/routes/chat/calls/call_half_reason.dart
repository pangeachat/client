import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Why one device ended a call without a full recording or a full transcript.
///
/// One vocabulary for three readers: the transcript half (`reason`, written
/// only for the causes no older field states), the Sentry report, and the
/// transcript dialog. Two causes already have their own fields on the half and
/// are never written as a `reason` too: a refused microphone is
/// `capture_refused`, and an unsubscribed speaker is
/// `chunks_refused_unsubscribed`. A capped recording is `truncated` on the
/// audio half. Those three, and a failed speech-to-text, are named here so the
/// report can carry them, and are read back from their own fields.
enum CallHalfReason {
  /// Another of this account's devices was the one recording.
  notCarrier('not_carrier'),

  /// The audio tap on this device could not be attached, or died twice.
  tapFailed('tap_failed'),

  /// The microphone never opened, for example because permission was refused.
  micRefused('mic_refused'),

  /// The app stopped during the call and this half was rebuilt on the next
  /// launch from what had been saved by then.
  recoveredPartial('recovered_partial'),

  /// The recording reached its length or size ceiling.
  capped('capped'),

  /// The speaker had no subscription, so nothing was transcribed.
  notSubscribed('not_subscribed'),

  /// Speech-to-text failed for every piece, so the half has no words.
  sttFailed('stt_failed'),

  /// The call never learned its key, so nothing could be posted at all.
  noCallKey('no_call_key');

  const CallHalfReason(this.wire);

  final String wire;

  /// Whether this cause is written as the half's own `reason` field. The rest
  /// are stated by older fields (see the enum's docs) and are never repeated.
  bool get writtenOnHalf =>
      this == notCarrier || this == tapFailed || this == recoveredPartial;

  /// The reason [raw] names, or null. Tolerant: room content is somebody
  /// else's word, and an unknown or malformed value reads as "did not say".
  static CallHalfReason? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final reason in values) {
      if (reason.wire == raw) return reason;
    }
    return null;
  }
}

/// The reason this device writes on its own transcript half, or null.
///
/// Only the causes no older field states (see [CallHalfReason.writtenOnHalf]).
/// A refused microphone outranks both, and it already has `capture_refused`,
/// so it leaves this empty. A call nobody answered recorded nothing by design
/// and gets no reason.
CallHalfReason? writerReason({
  required bool answered,
  required bool captureRefused,
  required bool tapFailed,
  required bool wasCarrier,
}) {
  if (!answered || captureRefused) return null;
  if (tapFailed) return CallHalfReason.tapFailed;
  if (!wasCarrier) return CallHalfReason.notCarrier;
  return null;
}

/// The one reason this device's call ended without a full recording or
/// transcript, or null when it ended with both. First match wins, most
/// fundamental first: a call with no key could post nothing, a microphone that
/// never opened recorded nothing, and so on down to a recording that was only
/// cut at its ceiling.
CallHalfReason? callHalfOutcome({
  required bool answered,
  required bool hasCallKey,
  required bool captureRefused,
  required bool tapFailed,
  required bool wasCarrier,
  required bool capped,
  required bool hasWords,
  required int chunksLost,
  required int chunksRefusedUnsubscribed,
}) {
  if (!answered) return null;
  if (!hasCallKey) return CallHalfReason.noCallKey;
  if (captureRefused) return CallHalfReason.micRefused;
  if (tapFailed) return CallHalfReason.tapFailed;
  if (!wasCarrier) return CallHalfReason.notCarrier;
  if (!hasWords && chunksRefusedUnsubscribed > 0) {
    return CallHalfReason.notSubscribed;
  }
  if (!hasWords && chunksLost > chunksRefusedUnsubscribed) {
    return CallHalfReason.sttFailed;
  }
  if (capped) return CallHalfReason.capped;
  return null;
}

/// What a call-half outcome is reported to Sentry as. One type, so every
/// outcome lands in one issue and the `call_half_reason` tag splits it.
class CallHalfOutcomeReport implements Exception {
  final CallHalfReason reason;

  const CallHalfOutcomeReport(this.reason);

  @override
  String toString() =>
      'A call ended without a full recording or transcript on this device';
}

/// The key prefix [reportCallHalfOutcome] spends, so a test can find it.
const kCallHalfOutcomeKey = 'call_half_outcome';

/// Where an outcome report goes: the app's error reporter. A seam only so a
/// test can capture exactly what is sent.
typedef CallHalfOutcomeSink =
    Future<void> Function({
      required Object e,
      StackTrace? s,
      required Map<String, dynamic> data,
      SentryLevel? level,
      Map<String, String>? tags,
    });

@visibleForTesting
CallHalfOutcomeSink callHalfOutcomeSink = ErrorHandler.logError;

/// The [reportCallHalfOutcome] keys spent this app session.
final Set<String> _reportedOutcomes = {};

@visibleForTesting
void resetCallHalfOutcomesForTest() {
  _reportedOutcomes.clear();
  callHalfOutcomeSink = ErrorHandler.logError;
}

/// Reports [reason] once per [onceKey] (one call or one recovered item) per
/// app session.
///
/// Counts and timings only: no call key, room id or user id, because a call's
/// room id is a credential for that call (org voice-video-calls doc) and the
/// speech is the learner's. [hangupToPostedMs] is null when the half never
/// posted in this run. The stack is empty on purpose: Sentry then groups by
/// the exception type alone, so every call site lands in one issue.
Future<void> reportCallHalfOutcome(
  CallHalfReason reason, {
  required String onceKey,
  int? hangupToPostedMs,
  int? callSeconds,
}) async {
  if (!_reportedOutcomes.add('$kCallHalfOutcomeKey:$onceKey')) return;
  final event = callHalfOutcomeEvent(
    reason,
    hangupToPostedMs: hangupToPostedMs,
    callSeconds: callSeconds,
  );
  await callHalfOutcomeSink(
    e: CallHalfOutcomeReport(reason),
    s: StackTrace.empty,
    level: event.level,
    tags: event.tags,
    data: event.data,
  );
}

/// What [reportCallHalfOutcome] sends besides the exception: its severity,
/// its searchable tag and its counts. Separate so a test can read it.
@visibleForTesting
({SentryLevel level, Map<String, String> tags, Map<String, dynamic> data})
callHalfOutcomeEvent(
  CallHalfReason reason, {
  int? hangupToPostedMs,
  int? callSeconds,
}) => (
  // A state, not a fault, for the three causes that are expected product
  // states; a warning for the ones that lose speech the learner said.
  level:
      reason == CallHalfReason.notCarrier ||
          reason == CallHalfReason.notSubscribed ||
          reason == CallHalfReason.micRefused
      ? SentryLevel.info
      : SentryLevel.warning,
  tags: {'call_half_reason': reason.wire},
  data: {
    'reason': reason.wire,
    'hangup_to_posted_ms': hangupToPostedMs,
    'call_seconds': callSeconds,
  },
);
