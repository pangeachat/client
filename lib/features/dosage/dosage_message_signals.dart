import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/dosage/dosage_audio_signals.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/dosage/dosage_message_event.dart';
import 'package:fluffychat/features/dosage/dosage_signals_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';

/// The single place the "a learner sent a chat message" dosage signals are
/// emitted: the message envelope (for EVERY sent message) plus a tick of
/// engagement activity. Every learner-text send path calls this so the logic
/// lives here, not copy-pasted per call site.
///
/// Fire-and-forget and never throws: it hands off to [DosageSignalsRepo] and
/// [DosageEngagementTracker] (both best-effort, no-op unless the dosage flags
/// are enabled) without awaiting. Send-then-POST — pass the RESOLVED Matrix
/// event id; a null/blank id means the send didn't land, so nothing counts.
class DosageMessageSignals {
  DosageMessageSignals._();

  static void emitForSentMessage({
    required String roomId,
    required String? userId,
    required String? deviceId,
    required String? accessToken,
    required String? msgEventId,
    required String body,
    int? tokenCount,
    String? langCode,
    String? editEventId,
    DateTime? ts,
    http.Client? client,
    DosageEngagementTracker? tracker,
    void Function(bool delivered)? onEnvelopeSettled,
  }) {
    // Called on EVERY exit, exactly once, whenever a caller supplied it. A
    // caller that tracks unconfirmed envelopes (the voice send, whose coverage
    // depends on them) would otherwise be left with one outstanding forever on
    // the guard paths below, and withhold its counter permanently.
    var settled = false;
    void settle({required bool delivered}) {
      if (settled) return;
      settled = true;
      try {
        onEnvelopeSettled?.call(delivered);
      } catch (e, s) {
        unawaited(
          ErrorHandler.logErrorOnce(
            key: 'dosage-envelope-settle',
            e: e,
            s: s,
            data: {"signal": "envelope-settle", "delivered": delivered},
          ),
        );
      }
    }

    // Best-effort BOUNDARY: nothing in the dosage emit — including the
    // synchronous envelope build and the engagement tick — may ever escape into
    // the caller's send/save flow. The whole body is guarded and swallowed.
    try {
      // An edit is a Matrix replacement event with a NEW event id but the SAME
      // learner turn. Emitting for it would add a second message envelope and a
      // second engagement tick for one turn, so a send that targets an edit
      // ([editEventId] set) counts nothing here.
      if (editEventId != null) {
        // Nothing was sent, so nothing is outstanding — not a loss.
        settle(delivered: true);
        return;
      }

      // The server rejects placeholder ids, so an unresolved send counts nothing
      // — neither the envelope nor the engagement tick. Matches the repo's
      // blank-id guard (trim) so a whitespace-only id records nothing either.
      if (msgEventId == null || msgEventId.trim().isEmpty) {
        // The send itself did not land, so there is no message for the server to
        // be missing. Nothing outstanding.
        settle(delivered: true);
        return;
      }

      final events = [
        DosageMessageEvent.fromSentMessage(
          roomId: roomId,
          msgId: msgEventId,
          ts: ts ?? DateTime.now(),
          body: body,
          tokenCount: tokenCount,
          langCode: langCode,
        ),
      ];

      if (onEnvelopeSettled == null) {
        // The unchanged path every text send takes: fire, forget, never inspect
        // the status.
        unawaited(
          DosageSignalsRepo.postMessageEvents(
            events: events,
            accessToken: accessToken,
            client: client,
          ).catchError((Object e, StackTrace s) {
            unawaited(
              ErrorHandler.logErrorOnce(
                key: 'dosage-message-events-post',
                e: e,
                s: s,
                data: const {"signal": "message-events"},
              ),
            );
          }),
        );
      } else {
        // Still fire-and-forget for the CALLER — nothing below is awaited — but
        // the outcome is reported so a coverage declaration can depend on it.
        unawaited(
          DosageSignalsRepo.postMessageEventsForDelivery(
            events: events,
            accessToken: accessToken,
            client: client,
          ).then(
            (delivered) => settle(delivered: delivered),
            onError: (Object e, StackTrace s) {
              settle(delivered: false);
              unawaited(
                ErrorHandler.logErrorOnce(
                  key: 'dosage-message-events-delivery',
                  e: e,
                  s: s,
                  data: const {"signal": "message-events-delivery"},
                ),
              );
            },
          ),
        );
      }

      // Resolve the ACCOUNT's tracker (per-account, so accounts never merge);
      // an unknown account (empty userId) records no engagement tick. The
      // tracker itself guards an empty device id.
      final t = tracker ?? DosageEngagementTracker.forAccount(userId ?? "");
      t?.recordActivity(
        userId: userId ?? "",
        deviceId: deviceId ?? "",
        accessToken: accessToken,
      );
    } catch (e, s) {
      // A throw somewhere in the emit means we cannot claim the envelope was
      // sent. Reporting it as undelivered withholds the period rather than
      // licensing a zero we did not observe.
      settle(delivered: false);
      // Even the error report is best-effort. ErrorHandler.logError is async, so
      // a Sentry failure (e.g. uninitialised in a bare background isolate)
      // surfaces as a REJECTED future, which a synchronous try/catch can't
      // observe — attach catchError and detach it so it can never reach the
      // send flow as an unhandled error.
      unawaited(
        ErrorHandler.logError(
          e: e,
          s: s,
          level: SentryLevel.warning,
          data: {"roomId": roomId},
          // silent-ok: this is the error report itself failing.
        ).catchError((_) {}),
      );
    }
  }

  /// Whether a successful resend ([Event.sendAgain]) is a learner text turn that
  /// should emit an envelope. Only a text resend counts — a file/media resend
  /// carries no learner text. An edit resend is filtered separately by
  /// [emitForSentMessage]'s edit guard.
  static bool isResendableLearnerText(String messageType) =>
      messageType == MessageTypes.Text;

  /// The learner's own text for a message [content]. Only strips the rich-reply
  /// quoted fallback when the message actually IS a reply — keyed on the reply
  /// RELATION (`m.relates_to.m.in_reply_to`), NOT on the body shape. So ordinary
  /// learner text that merely begins with a `> <@…>`-looking line is counted in
  /// full, and a forward (whose `m.relates_to` was removed) is never stripped.
  static String learnerText(Map<String, dynamic> content) =>
      PangeaMessageEvent.bodyWithoutReplyFallback(content);

  /// Emits the learner-message signals for a resend of a failed send
  /// ([Event.sendAgain], which resends then resolves the new event id).
  /// Fire-and-forget; returns the future so tests can await it. It uses the
  /// RESOLVED (post-resend) event id, counts only the learner's own text (reply
  /// fallback stripped), and skips a file/media resend and an edit replacement —
  /// neither is a new learner turn.
  ///
  /// A resent voice message is the exception among media: it records its
  /// `voice_send` row (duration) under the RESOLVED id, exactly as a first-time
  /// send does in chat.dart, so it counts toward speaking minutes (#9857).
  static Future<void> emitForResend(
    Event event, {
    http.Client? client,
    DosageEngagementTracker? tracker,
  }) async {
    // Read before the resend: a successful sendFileEvent drops the cached file.
    final cachedBytes =
        event.room.sendingFilePlaceholders[event.eventId]?.bytes;
    final String? resolvedId;
    try {
      resolvedId = await event.sendAgain();
    } catch (e, s) {
      // The resend itself failed (e.g. a file whose bytes are no longer cached
      // makes sendAgain throw); nothing to emit, and this best-effort path must
      // never throw into its fire-and-forget caller. The failure is the
      // learner's resend, not telemetry, and no other frame sees it.
      unawaited(
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {
            "signal": "resend",
            "roomId": event.room.id,
            "messageType": event.messageType,
          },
        ),
      );
      return;
    }
    // The resend already succeeded above; the dosage emit is pure telemetry and
    // must never disturb it, so the whole emit (argument reads included) is
    // guarded and swallowed.
    try {
      if (event.messageType == MessageTypes.Audio) {
        final info = event.content['info'];
        final reported = info is Map ? info['duration'] : null;
        DosageAudioSignals.recordVoiceMessage(
          msgId: resolvedId,
          roomId: event.room.id,
          durationMs: voiceMessageDurationMs(
            reported: reported is num ? reported.toInt() : 0,
            bytes: cachedBytes ?? Uint8List(0),
          ),
          userId: event.room.client.userID,
          accessToken: event.room.client.accessToken,
        );
        return;
      }
      if (!isResendableLearnerText(event.messageType)) return;
      emitForSentMessage(
        roomId: event.room.id,
        userId: event.room.client.userID,
        deviceId: event.room.client.deviceID,
        accessToken: event.room.client.accessToken,
        msgEventId: resolvedId,
        body: learnerText(event.content),
        editEventId: event.relationshipType == RelationshipTypes.edit
            ? event.eventId
            : null,
        client: client,
        tracker: tracker,
      );
    } catch (e, s) {
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'dosage-resend-emit',
          e: e,
          s: s,
          data: const {"signal": "resend-emit"},
        ),
      );
    }
  }

  /// Emits the message envelope for a FORWARDED message's content (a
  /// `ContentShareItem`): it sends [content] into [room], then — for text only —
  /// emits under the RESOLVED event id, counting only the learner's own text.
  /// Non-text forwards send but emit nothing. Fire-and-forget; returns the
  /// future so tests can await it, and never throws.
  static Future<void> emitForForwardedContent(
    Room room,
    Map<String, dynamic> content, {
    http.Client? client,
    DosageEngagementTracker? tracker,
  }) async {
    final String? resolvedId;
    try {
      resolvedId = await room.sendEvent(content);
    } catch (e, s) {
      // The forward itself failed. Nothing to emit, and no other frame sees it.
      unawaited(
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {
            "signal": "forward",
            "roomId": room.id,
            "msgtype": content['msgtype']?.toString(),
          },
        ),
      );
      return;
    }
    // The forward already sent above; the dosage emit is pure telemetry and must
    // never disturb it, so the whole emit is guarded and swallowed.
    try {
      if (content['msgtype'] != MessageTypes.Text) return;
      emitForSentMessage(
        roomId: room.id,
        userId: room.client.userID,
        deviceId: room.client.deviceID,
        accessToken: room.client.accessToken,
        msgEventId: resolvedId,
        body: learnerText(content),
        client: client,
        tracker: tracker,
      );
    } catch (e, s) {
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'dosage-forward-emit',
          e: e,
          s: s,
          data: const {"signal": "forward-emit"},
        ),
      );
    }
  }
}
