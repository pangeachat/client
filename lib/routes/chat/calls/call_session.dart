import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'package:matrix/matrix.dart' show Logs, MatrixEvent;
import 'package:permission_handler/permission_handler.dart';

import 'package:fluffychat/features/dosage/dosage_audio_signals.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_recorder.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_upload_state_store.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_half_in_flight.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/call_key_clock.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_timeline_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_outbox.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_sink.dart';
import 'package:fluffychat/routes/chat/calls/ring_player.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/calls/transcript_segments.dart';
import 'package:fluffychat/routes/chat/calls/transcript_writer.dart';
import 'package:fluffychat/routes/chat/calls/whole_call_transcriber.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

import 'package:matrix/matrix.dart'
    as matrix
    show Event, EventStatusExtension, Room, User;

import 'package:pangea_call_capture/pangea_call_capture.dart'
    show CallForegroundControl;

/// The caller's looping call cues (#8807): a ringback while ringing out, and a
/// reconnecting tone while the caller's own link to the SFU recovers. The
/// call-cut cue is a one-shot, not a loop, so it is not one of these.
enum _RingCue { ringback, reconnecting }

/// Where this device's halves sit in a call the learner moved between their
/// devices (client#9173): filled once before the record finishes, read by the
/// transcript and audio writers.
class _HalfLinks {
  ({String? continuedFrom, String? handedOverTo})? value;
}

/// What the hangup path knows about this device's halves that the writers
/// built in [CallSession.start] read later: whether anyone answered (a call
/// nobody answered gets no reason), when the call was hung up, and when this
/// device's transcript half was confirmed sent.
class _HalfFacts {
  bool answered = false;
  DateTime? hungUpAt;
  DateTime? transcriptPostedAt;
}

/// One call, owned ABOVE the widget tree.
///
/// A call is not a screen. The user minimizes it, reads other chats, comes
/// back — and the earlier design, where a page owned the call and disposing
/// the page hung it up, made that impossible by construction. This object owns
/// the call's lifecycle; panels and tiles are just views of it, free to mount
/// and unmount without touching the call.
///
/// Everything the recording needs is captured at construction — the room, the
/// ids, the languages, the analytics callback — so the record is written even
/// if every widget is long gone by the time the last chunk lands.
class CallSession extends ChangeNotifier {
  final matrix.Room room;

  /// Whether the call was asked for with video. What the timeline records is
  /// [usedVideo] — what actually happened — not this.
  final bool videoRequested;

  /// The ring this device answered, when answering. Null when placing.
  final String? notificationEventId;

  /// Tests hand in a player with a fake sound; the app builds the real one.
  final RingPlayer? tonesOverride;

  /// The CALLER's membership event id, carried by the ring this device
  /// answered. Null when placing (the caller's own echo stands in) and null
  /// on sessions that never saw a ring.
  final String? callerMembershipEventId;

  /// The two strings the ANDROID platform renders for an ongoing call: the
  /// notification's mute button, and the channel's name in system settings.
  /// The plugin cannot translate them, so they are handed in from where a
  /// BuildContext exists. Null on every other platform, and in tests.
  final ({String mute, String channel})? platformLabels;

  final CallMedia media;
  final ActiveCall call;
  final CallRecord _record;

  /// The transcript publisher this session wired up, exposed so a test can
  /// prove the wiring EXISTS. Everything under this feature was built and
  /// green while nothing in the app ever wrote a transcript, because the
  /// publisher was optional and no caller supplied it. Parts that all work
  /// and are not connected read as a working feature and ship a dark one.
  @visibleForTesting
  TranscriptPublisher? get transcriptPublisher => _record.publishTranscript;

  /// The record this session writes through, exposed so a test can drive the
  /// REAL finish path. Calling the publisher directly proves only that a
  /// parameter exists; what needs proving is that the session fills it in.
  @visibleForTesting
  CallRecord get record => _record;

  final String? _myUserId;
  final String? _peerUserId;
  final _HalfLinks _halfLinks;
  final _HalfFacts _halfFacts;
  final CallAudioRecorder? _audioRecorder;

  /// Marks the call answered, as the hangup path does from the call itself,
  /// so a test can publish this device's half through the real writer.
  @visibleForTesting
  set halfAnsweredForTest(bool answered) => _halfFacts.answered = answered;

  /// The links the audio half was handed when it was published, so a test can
  /// see that the audio half carries the same links as the transcript half.
  @visibleForTesting
  ({String? continuedFrom, String? handedOverTo})? get audioHalfLinksForTest =>
      _audioRecorder?.halfLinks;

  bool _muted = false;
  bool _camera = false;

  /// The last-seen ownership hold state, so the camera can be restored exactly
  /// once on the held->unheld edge.
  bool _wasMediaHeld = false;
  bool _usedVideo = false;
  bool _reachedCall = false;
  bool _minimized = false;

  /// Whether the call was minimized before the ownership prompt forced it full
  /// screen, or null when the prompt forced nothing or the learner has changed
  /// the view since. Only this needs keeping: the prompt forces the call only
  /// when it was not already full screen.
  bool? _minimizedBeforePrompt;
  bool _hadOwnershipPrompt = false;
  bool _over = false;
  bool _recordingFinished = false;

  /// How many widgets are currently SHOWING this call — the in-chat panel or
  /// tile registers itself while mounted for the call's room. When nobody is
  /// presenting, the global floating tile takes over, so the call is always
  /// reachable wherever the user has navigated.
  int _presenters = 0;

  Timer? _tick;

  /// Tells the call each time the app comes back to the foreground, which is
  /// when Android will let an unprotected call start its service. Only on a
  /// call that has a service to start; null everywhere else.
  AppLifecycleListener? _lifecycle;

  /// Fires when the session is over and should be released by its holder.
  final void Function(CallSession) _onReleased;

  CallSession._({
    required this.room,
    required this.videoRequested,
    required this.notificationEventId,
    required this.media,
    required this.call,
    required CallRecord record,
    required String? myUserId,
    required String? peerUserId,
    required void Function(CallSession) onReleased,
    String? rejoinAnchor,
    DateTime? rejoinSince,
    this.callerMembershipEventId,
    this.platformLabels,
    this.tonesOverride,
    bool fullscreen = false,
    _HalfLinks? halfLinks,
    _HalfFacts? halfFacts,
    CallAudioRecorder? audioRecorder,
  }) : _record = record,
       _audioRecorder = audioRecorder,
       _halfLinks = halfLinks ?? _HalfLinks(),
       _halfFacts = halfFacts ?? _HalfFacts(),
       _myUserId = myUserId,
       _peerUserId = peerUserId,
       _fullscreen = fullscreen,
       _onReleased = onReleased {
    _camera = videoRequested;
    // The recording is saved during the call under the call's key, read on
    // each write because it is often learned after the recording starts.
    _audioRecorder?.spoolCallKey = () => _callIdentity.key;
    // What the ongoing-call notification says. The call only knows the room;
    // the session knows who the conversation is with.
    call.foregroundLabel =
        peer?.calcDisplayname() ?? room.getLocalizedDisplayname();
    call.foregroundMuteLabel = platformLabels?.mute ?? '';
    call.foregroundChannelName = platformLabels?.channel ?? '';
    // The notification's buttons act on THIS session, through the same
    // controls the screen uses -- one mute path, one hangup path.
    _foregroundActions();
    // A refused service start is owed again at the next moment it is legal,
    // and coming back to the app is that moment -- including the instant the
    // microphone dialog closes on a first call (#410). Wired before the call
    // starts, so no return to the app is missed.
    if (call.hasForegroundService) {
      _lifecycle = AppLifecycleListener(onResume: call.appResumed);
    }
    // Android 13+ shows no notification without this. Asked at call start --
    // the moment its value is self-evident -- and a refusal costs only the
    // visible chip: the foreground service, which is the actual survival
    // mechanism, runs either way.
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(
        Permission.notification.request().catchError((Object e) {
          Logs().w('Could not ask for the notification permission: $e');
          return PermissionStatus.denied;
        }),
      );
    }
    call.addListener(_onCallChanged);
    call.start(
      room,
      video: videoRequested,
      // Being rung is what makes this an answer. Derived from the room it
      // would be wrong exactly when the caller had already given up.
      answering: notificationEventId != null,
      rejoinAnchor: rejoinAnchor,
      rejoinSince: rejoinSince,
    );
  }

  /// Builds a session with every dependency the call and its record need,
  /// captured NOW. Nothing is read from a BuildContext later, because there is
  /// no widget whose lifetime this depends on.
  factory CallSession.start({
    required matrix.Room room,
    required bool video,
    required CallService callService,
    required ChunkTranscriber transcribe,
    required String userL1,
    required String userL2,
    required CallAnalyticsSink analytics,
    required void Function(CallSession) onReleased,

    /// Whether the invoking user is subscribed, read LIVE at run time (never
    /// cached), and how a peer's `(l1, l2)` languages resolve. Both are the
    /// whole-call transcriber's controller-facing seams, supplied by the widget
    /// layer that holds those controllers; null on a path that does not wire the
    /// feature (a test, or before the controllers exist), which leaves the
    /// transcriber unwired and the call byte-for-byte as before.
    bool Function()? isSubscribed,
    Future<({String? l1, String? l2})> Function(String userId)? peerLanguages,
    String? notificationEventId,
    String? rejoinAnchor,
    DateTime? rejoinSince,
    String? callerMembershipEventId,

    /// The lifetime of the ring this call answers, when it answers one: how
    /// long a sibling could have kept ringing for the same call.
    Duration? answeredRingLifetime,
    ({String mute, String channel})? platformLabels,

    /// Whether the call covers the whole app from its first frame. See
    /// [CallSession.fullscreen]: only a call answered on a non-active account
    /// asks for this, because it has no chat pane to be presented in.
    bool fullscreen = false,

    /// The activity session this call is played for, or null for an ordinary
    /// call. Carried on the ring and the call card (activities-by-call
    /// contract, section 2); nothing else about the call changes.
    String? activityRoomId,
    @visibleForTesting RingPlayer? tonesOverride,
    @visibleForTesting CallMedia? mediaOverride,
    @visibleForTesting CallCaptureService? captureOverride,
    @visibleForTesting CallForegroundControl? foregroundOverride,
    @visibleForTesting CallRecord? recordOverride,
  }) {
    final media = mediaOverride ?? CallMedia();
    // An ordinary call accepts the speaker's L1 back; a call played as an
    // activity is held to the L2, as a voice message is, because offered the
    // L1 the provider leaned toward it. One value for every path that
    // transcribes this call's audio -- the live sink, the recording half and
    // the whole-call backfill -- so no path writes a second transcript of the
    // same call in the other language.
    final allowSpeakerL1 = activityRoomId == null;
    final transcripts = CallTranscriptSink(
      transcribe: transcribe,
      userL1: userL1,
      userL2: userL2,
      allowSpeakerL1: allowSpeakerL1,
    );
    // WHO IS WRITING THIS HALF, READ ONCE HERE -- shared with the transcript
    // half's own identical latch below, and for the identical reason: the
    // audio recording's transaction id is keyed by (call key, sender,
    // device) exactly as the transcript's is, and both have to be frozen for
    // the whole call rather than re-read per attempt.
    final audioSenderId = room.client.userID ?? '';
    final audioDeviceId = room.client.deviceID;

    // The recording-based call transcript, read ONCE here and used to gate both
    // the recorder's transcription below and CallRecord's preference for it. On
    // by default (see [Environment.callRecordingTranscript]); off, both stay
    // unwired: the recorder never transcribes and its
    // audio path is byte-for-byte today's, and CallRecord publishes the live
    // 45-second transcript half exactly as before -- so the feature reverts by
    // flipping this one flag.
    final recordingTranscript = Environment.callRecordingTranscript;

    // Owns this device's own call-audio-recording half from first frame to
    // upload. A plain field, never overridden in a test the way [capture] and
    // [record] are: it does nothing unless [capture] actually feeds it a run
    // (see [CallCaptureService.audioRecording]), so an unused instance in a
    // test that never starts a real recording costs nothing and touches
    // neither the network nor the room.
    final audioRecorder = CallAudioRecorder(
      senderId: audioSenderId,
      deviceId: audioDeviceId,
      // Plain upload: Pangea creates its rooms unencrypted (see
      // `transcript_writer.dart`'s own `encrypted` parameter for the
      // precedent), so there is no attached-file key to produce and nothing
      // downstream ever needs to decrypt this.
      upload: callService.uploadCallAudio,
      // #Pangea
      // Uploaded as Ogg Opus, about a tenth of the WAV.
      encodeAudio: encodeCallAudioOpus,
      // Pangea#
      send: (content, txid) =>
          room.sendEvent(content, type: CallAudioContent.relType, txid: txid),
      // Read FRESH at finish, never latched at run start: the anchor is
      // read off the SFU's join response, which can arrive after the
      // recording has already started, and [media] is the one place both
      // this and the transcript's own clockAnchor read it from -- reading it
      // any earlier could leave this half with no anchor while the
      // transcript half, reading the same source later, had a perfectly
      // good one.
      clockAnchor: () => media.clockAnchor,
      // Durable, not merely in-memory: SharedPreferences, the same store
      // `CallBreadcrumb` uses for the same reason -- a retry that only
      // failed at the send step, possibly in a process that has since
      // restarted, must not re-upload a recording that already landed.
      uploadStateStore: const SharedPreferencesCallAudioUploadStateStore(),
      // Wired ONLY when the recording-based transcript feature is on. Off (the
      // default) these stay null, so the recorder never transcribes and its
      // audio path is unchanged. The two languages are the speaker's own,
      // frozen at t0 exactly as the live sink above froze them, so this half
      // and the live one can never disagree about the language.
      transcribe: recordingTranscript ? transcribe : null,
      userL1: recordingTranscript ? userL1 : null,
      userL2: recordingTranscript ? userL2 : null,
      allowSpeakerL1: allowSpeakerL1,
      // On the recording-based path the finished WAV is kept on disk (in
      // IndexedDB on the web) until its half is sent, so an app kill or a
      // parked upload resumes instead of losing it.
      // Off, the recording stays in memory exactly as before.
      pendingStore: recordingTranscript
          ? pendingCallAudioStoreForPlatform()
          : null,
      roomId: room.id,
    );

    // Built here rather than inline below, because the half published at the
    // end of the call has to state how much audio the CAPTURE PATH lost --
    // audio that never became a chunk, so the sink has never heard of it and
    // no count it keeps can carry it.
    final capture =
        captureOverride ??
        CallCaptureService(sink: transcripts, audioRecording: audioRecorder);

    // WHO IS WRITING THIS HALF, READ ONCE, HERE, WHILE THE CALL IS BEING SET UP.
    //
    // These two are not description, they are the IDENTITY the transcript
    // half's transaction id is built from -- `(call key, sender, device)` --
    // and an idempotency key has to be frozen for the whole operation rather
    // than re-read per attempt. `CallRecord` retries a failed publish three
    // times and freezes everything else it sends before the first one, for
    // exactly this reason: a resend only collapses server-side if it is the
    // same event. Read inside the closure below, these two were the one part
    // of the key that could change between attempts. A send that the server
    // accepted but whose response was lost, followed by a client that dropped
    // its login before the retry, published the same speech under a second
    // transaction id with no `device_id` on it -- so the homeserver stored two
    // events and the reader, which now groups by device, showed the learner
    // two devices and merged the duplicate speech. That is the precise loss the
    // per-device keying exists to prevent, coming back in through the retry.
    //
    // Frozen at BUILD rather than at publish, because this is the device that
    // did the recording and the recording is what the half is about. By the
    // time the last chunk has drained, `client.deviceID` answers a different
    // question: which device is signed in NOW.
    final writerUserId = room.client.userID ?? '';
    final writerDeviceId = room.client.deviceID;

    final halfFacts = _HalfFacts();

    // This device's transcript half, straight to the room. The first
    // confirmed send is stamped for the hangup-to-posted time the outcome
    // report carries.
    Future<String?> sendTranscriptEvent(
      Map<String, dynamic> content,
      String txnId,
    ) async {
      final eventId = await room.sendEvent(
        content,
        type: CallTranscriptContent.relType,
        txid: txnId,
      );
      if (eventId != null) halfFacts.transcriptPostedAt ??= DateTime.now();
      return eventId;
    }

    // The recording-based half is published SECONDS after hangup, once a
    // whole-recording speech-to-text round trip has returned -- by which point
    // a phone whose user has walked away has backgrounded, and the OS drops the
    // late send. The outbox remembers the built half on disk BEFORE the send
    // and replays it on the next launch or foreground if it did not land; the
    // deterministic transaction id makes the replay a no-op when it did. See
    // [CallService.flushPendingCallTranscripts] for the replay.
    //
    // OFF (the kill switch), this is the bare send -- byte-for-byte the behaviour
    // before the feature, the outbox never constructed or touched. The problem
    // it solves is specific to the recording-based path: the live-chunk half
    // publishes FIRST, before that STT, so it is not late.
    final TranscriptSender transcriptSend = recordingTranscript
        ? CallTranscriptOutbox().guard(
            room.id,
            writerUserId,
            sendTranscriptEvent,
          )
        : sendTranscriptEvent;

    // The whole-call transcriber (#8792), wired only when the recording-based
    // transcript feature is on AND the widget layer supplied the controller
    // seams. Off (the kill switch), or in a test that does not pass them, this stays
    // null and CallRecord's own-half flow is byte-for-byte unchanged. When wired,
    // the transcriber still gates itself on the flag and the invoker's LIVE
    // subscription at run time, so building it here commits to nothing.
    final wholeCallTranscriber =
        recordingTranscript && isSubscribed != null && peerLanguages != null
        ? WholeCallTranscriber.forCall(
            room: room,
            transcribe: transcribe,
            isSubscribed: isSubscribed,
            peerLanguages: peerLanguages,
            allowSpeakerL1: allowSpeakerL1,
          )
        : null;

    // Where this device's halves sit in a call the learner moved between their
    // devices (client#9173). Filled once by the session before the record
    // finishes, and read by both writers below.
    final halfLinks = _HalfLinks();

    // This device's transcript half, written through [send]. One function for
    // the real publish and for freezing the live half into the durable
    // recording record, so the two can never build different events.
    Future<bool> writeHalf(
      TranscriptSender send, {

      required String callKey,
      required List<TranscriptSegment> segments,
      required int chunksCaptured,
      required int chunksTranscribed,
      required int chunksLost,
      required int chunksRefusedUnsubscribed,
      required int chunksSuppressed,
      required bool captureRefused,
      required bool drainComplete,
      String? langCode,
      int? spokenMs,
      CallHalfReason? reason,
    }) => writeCallTranscript(
      send: send,
      callKey: callKey,
      // Both taken from the latches above, never read off the client
      // here: this closure runs once per RETRY, and the transaction
      // id built from these two is what makes a retry a retry.
      senderId: writerUserId,
      // The ACCOUNT above, and the DEVICE here, because they answer
      // two different questions and one of them used to answer both.
      // Two of a learner's devices in one call write two halves of
      // what that person said; keyed by the account alone those two
      // halves are indistinguishable, and the reader keeps one and
      // presents it as the whole of it.
      deviceId: writerDeviceId,
      segments: segments,
      chunksCaptured: chunksCaptured,
      chunksTranscribed: chunksTranscribed,
      chunksLost: chunksLost,
      chunksRefusedUnsubscribed: chunksRefusedUnsubscribed,
      chunksSuppressed: chunksSuppressed,
      captureRefused: captureRefused,
      drainComplete: drainComplete,
      // Read here rather than threaded through the record's
      // publisher, the same seam that already closes over the
      // clock anchor below. Both are frozen long before this can
      // run -- the recorder ends its last run, which is the only
      // thing that discards a chunk or counts a dropped one, and
      // only then closes the sink the record waits on -- so the
      // record's rule that a resend must carry the same bytes
      // holds for them as it does for the counts it reads once.
      chunksDiscarded: transcripts.chunksDiscarded,
      captureDroppedMs: capture.captureDroppedMs,
      // Read from the same seam and frozen by the same ordering: a
      // run's extent is recorded where the run ends, and the last run
      // has ended before the sink this record waits on is closed. The
      // count above says a stretch was handed over; these say WHICH,
      // which is what lets a reader ask whether the sibling that was
      // supposed to hold it actually did.
      keptSpans: capture.keptSpans,
      discardedSpans: capture.discardedSpans,
      // The room inflates what it is handed, and the server's limit
      // applies to the inflated event.
      encrypted: room.encrypted,
      langCode: langCode,
      spokenMs: spokenMs,
      // Read from the LATCH here, not measured here. It was taken
      // when this device joined the SFU, minutes before this runs,
      // and reading the two clocks now would measure the call's own
      // length instead of the disagreement between them.
      //
      // Closed over rather than threaded through CallRecord: the
      // record is deliberately free of anything to do with media,
      // and this is the same seam that already knows the room.
      clockAnchor: media.clockAnchor,
      continuedFrom: halfLinks.value?.continuedFrom,
      handedOverTo: halfLinks.value?.handedOverTo,
      // Why this device's half is short or empty, from facts the hangup has
      // already frozen (the capture has stopped before the record finishes),
      // so the half frozen for a resume and the half published agree.
      reason:
          reason ??
          writerReason(
            answered: halfFacts.answered,
            captureRefused: captureRefused,
            tapFailed: !capture.canCapture,
            wasCarrier: capture.wasCarryingBeforeLastStop,
          ),
    );

    // The live transcript as it stands, for the copy saved during the call:
    // what a launch after a kill publishes. Rebuilt only when a chunk has
    // come back since the last one.
    ({String key, int captured, int returned})? snapshotOf;
    ({Map<String, dynamic> content, String txnId})? snapshot;
    audioRecorder.liveTranscriptSnapshot = (String callKey) async {
      final now = (
        key: callKey,
        captured: transcripts.chunksCaptured,
        returned: transcripts.chunkCount,
      );
      if (snapshot != null && snapshotOf == now) return snapshot;
      ({Map<String, dynamic> content, String txnId})? built;
      await writeHalf(
        (content, txnId) async => built = (content: content, txnId: txnId),
        callKey: callKey,
        segments: transcripts.segments,
        chunksCaptured: transcripts.chunksCaptured,
        chunksTranscribed: transcripts.chunksTranscribed,
        chunksLost: transcripts.chunksLost,
        chunksRefusedUnsubscribed: transcripts.chunksRefusedUnsubscribed,
        chunksSuppressed: transcripts.chunksSuppressed,
        captureRefused: media.captureRefused,
        // The call is still running: chunks are in flight and the half is
        // known not to be everything that was said.
        drainComplete: false,
        langCode: transcripts.langCode,
        spokenMs: transcripts.spokenMs,
        reason: CallHalfReason.recoveredPartial,
      );
      snapshotOf = now;
      return snapshot = built;
    };

    final record =
        recordOverride ??
        CallRecord(
          roomId: room.id,
          // A call played as an activity credits its words to the session.
          creditRoomId: activityRoomId,
          transcripts: transcripts,
          // The card names the activity session the call was played for, on
          // whichever side writes it; an ordinary call's card is unchanged.
          sendEvent: (content, txid) => room.sendEvent(
            CallNotification.tagged(content, activityRoomId),
            type: PangeaEventTypes.call,
            txid: txid,
          ),
          // The transcript half this device writes when the call ends. Built
          // here rather than inside CallRecord so the record stays testable
          // without a room, and so the ONE place that knows about the room --
          // its id, and whether it encrypts -- is the place that knows.
          publishTranscript:
              ({
                required String callKey,
                required List<TranscriptSegment> segments,
                required int chunksCaptured,
                required int chunksTranscribed,
                required int chunksLost,
                required int chunksRefusedUnsubscribed,
                required int chunksSuppressed,
                required bool captureRefused,
                required bool drainComplete,
                String? langCode,
                int? spokenMs,
              }) => writeHalf(
                transcriptSend,
                callKey: callKey,
                segments: segments,
                chunksCaptured: chunksCaptured,
                chunksTranscribed: chunksTranscribed,
                chunksLost: chunksLost,
                chunksRefusedUnsubscribed: chunksRefusedUnsubscribed,
                chunksSuppressed: chunksSuppressed,
                captureRefused: captureRefused,
                drainComplete: drainComplete,
                langCode: langCode,
                spokenMs: spokenMs,
              ),
          // Finalises and, if this device is still the one carrying the
          // recording, uploads and sends this device's call-audio half. See
          // `CallCaptureService.wasCarryingBeforeLastStop` for why THAT is
          // the fact this reads rather than `capture.isRecording`: by the
          // time `CallRecord.finish` runs, `ActiveCall.hangUp` has already
          // called `capture.stop()` (and `capture.finish()`), so
          // `isRecording` can never answer the question this needs asked.
          //
          // `wasCarrier` is read HERE, fresh, on every call -- `finish` is
          // idempotent and this closure may run again on a retried credit --
          // never cached, because `CallAudioRecorder.finish` is what re-
          // checks the SAME fact again through its own upload, and a stale
          // copy handed in once would defeat that. The parameter is named
          // `wasCarrier`, not `carriedOn`, precisely so this line cannot be
          // misread as the ownership arbiter's unrelated `carriedOn`: the value
          // is `capture.wasCarryingBeforeLastStop`, the recorder's carrier fact.
          publishCallAudio: ({required String? callKey}) =>
              audioRecorder.finish(
                wasCarrier: capture.wasCarryingBeforeLastStop,
                callKey: callKey,
              ),
          // Gated on the same flag as the recorder's transcription above: when
          // ON, CallRecord prefers this device's whole-recording segments over
          // the live-chunk ones and publishes the audio half FIRST so they are
          // ready to read; when OFF this is null and the live transcript-first
          // path is unchanged. `audioRecorder.recordingSegments` is filled by
          // `audioRecorder.finish`, which `publishCallAudio` above runs.
          recordingSegments: recordingTranscript
              ? () => audioRecorder.recordingSegmentsReady
              : null,
          recordingSpokenMs: recordingTranscript
              ? () => audioRecorder.recordingSpokenMs
              : null,
          // The credit-first finish (#9302): the recording is finalised and
          // made durable locally before the credit, with the live transcript
          // half frozen beside it for a resume after a kill. Both halves are
          // claimed for the finish's duration so a resume or outbox replay in
          // this process leaves them alone. All wired only on the
          // recording-based path, which is the one that publishes late.
          prepareCallAudio: recordingTranscript
              ? ({
                  required String? callKey,
                  Map<String, dynamic>? liveTranscriptContent,
                  String? transcriptTxnId,
                }) => audioRecorder.prepare(
                  wasCarrier: capture.wasCarryingBeforeLastStop,
                  callKey: callKey,
                  liveTranscriptContent: liveTranscriptContent,
                  transcriptTxnId: transcriptTxnId,
                )
              : null,
          buildLiveTranscript: recordingTranscript
              ? ({
                  required String callKey,
                  required List<TranscriptSegment> segments,
                  required int chunksCaptured,
                  required int chunksTranscribed,
                  required int chunksLost,
                  required int chunksRefusedUnsubscribed,
                  required int chunksSuppressed,
                  required bool captureRefused,
                  required bool drainComplete,
                  String? langCode,
                  int? spokenMs,
                }) async {
                  ({Map<String, dynamic> content, String txnId})? built;
                  await writeHalf(
                    (content, txnId) async =>
                        built = (content: content, txnId: txnId),
                    callKey: callKey,
                    segments: segments,
                    chunksCaptured: chunksCaptured,
                    chunksTranscribed: chunksTranscribed,
                    chunksLost: chunksLost,
                    chunksRefusedUnsubscribed: chunksRefusedUnsubscribed,
                    chunksSuppressed: chunksSuppressed,
                    captureRefused: captureRefused,
                    drainComplete: drainComplete,
                    langCode: langCode,
                    spokenMs: spokenMs,
                  );
                  return built;
                }
              : null,
          audioTxnIdFor: recordingTranscript
              ? (callKey) => CallAudioContent.txnId(
                  callKey,
                  audioSenderId,
                  audioDeviceId,
                )
              : null,
          transcriptTxnIdFor: recordingTranscript
              ? (callKey) => CallTranscriptContent.txnId(
                  callKey,
                  writerUserId,
                  writerDeviceId,
                )
              : null,
          // Runs the peer backfill once this device's own half is posted. Null
          // when the feature is unwired, which keeps the record's flow unchanged.
          backfillPeerTranscripts: wholeCallTranscriber?.transcribeAtCallEnd,
          analytics: analytics,
        );
    return CallSession._(
      room: room,
      videoRequested: video,
      notificationEventId: notificationEventId,
      media: media,
      call: ActiveCall(
        calls: callService,
        media: media,
        capture: capture,
        // Android's background survival; every other platform passes null
        // and the call behaves exactly as before.
        foreground:
            foregroundOverride ??
            (!kIsWeb && Platform.isAndroid
                ? const CallForegroundControl()
                : null),
        answeredRingLifetime: answeredRingLifetime,
        activityRoomId: activityRoomId,
      ),
      record: record,
      myUserId: callService.client.userID,
      peerUserId: room.directChatMatrixID,
      onReleased: onReleased,
      rejoinAnchor: rejoinAnchor,
      rejoinSince: rejoinSince,
      callerMembershipEventId: callerMembershipEventId,
      platformLabels: platformLabels,
      fullscreen: fullscreen,
      tonesOverride: tonesOverride,
      halfLinks: halfLinks,
      halfFacts: halfFacts,
      audioRecorder: audioRecorder,
    );
  }

  // ---------------------------------------------------------------- state

  bool get minimized => _minimized;

  /// Whether the call is showing over the whole app rather than inside its
  /// chat pane. A choice, not the default: the pane is where the call lives,
  /// and this is the "make it big" button every video product offers.
  ///
  /// Seeded by the constructor rather than only toggled, because one caller
  /// needs it true from the very first frame. A call answered on an account
  /// that is not the foregrounded one has no chat pane to live in -- its room
  /// belongs to another account, so navigating there would land on
  /// `RoomUnavailablePanel` -- and it is presented by [GlobalCallTile]
  /// instead. That tile renders the full [CallPanel] only when this is true;
  /// otherwise it renders `CallMiniTile`, which has neither hangup nor mute.
  /// Toggling after the session is published to `activeCall` would paint one
  /// frame of a call the learner has just answered and cannot end.
  bool get fullscreen => _fullscreen;
  bool _fullscreen;

  /// The activity session this call is played for, or null for an ordinary
  /// call.
  String? get activityRoomId => call.activityRoomId;

  /// The one screen this call belongs to: the activity it is played for, or
  /// otherwise its own chat. The call is presented there and only there, and
  /// the floating tile goes back there.
  String get homeRoomId => activityRoomId ?? room.id;

  /// The call's shared key once known (the caller's membership event id), or
  /// null before it is learned.
  String? get callKey => _callIdentity.key;

  /// Whether THIS learner ended the call: pressed end on screen, on the
  /// ongoing-call notification or on the system call screen. The other
  /// person ending it, a drop and a failure are not (an activity played by
  /// call then offers "Call again" and "I'm done").
  bool get endedByMe => _endedByButton;
  bool _endedByButton = false;

  /// The longest an activity call runs: the teacher's dashboard plays a
  /// recording only up to about 8.7 minutes, and transcription cost grows
  /// with every minute.
  static const activityCallCap = Duration(minutes: 8);

  bool _endedByCap = false;

  /// Why an activity call's end finishes the activity for this learner:
  /// `cap` when it ran to [activityCallCap], `hangup` when either person
  /// pressed end, null for a drop, a decline or a failure (finishes nobody).
  String? get finishReason => _endedByCap
      ? 'cap'
      : (_endedByButton || call.peerEndedCall)
      ? 'hangup'
      : null;

  /// Time left before [activityCallCap], for an activity call that has
  /// started; null otherwise.
  Duration? get activityTimeLeft => activityRoomId == null || !hadPeer
      ? null
      : activityCallCap - callDuration;

  /// Ends an activity call that has run to [activityCallCap] at [now]. Both
  /// apps may reach it together; each ends its own side, which is harmless.
  @visibleForTesting
  void checkActivityCap(DateTime now) {
    final began = callStartedAt;
    if (activityRoomId == null || !hadPeer || began == null || _over) return;
    if (_endedByCap || now.difference(began) < activityCallCap) return;
    _endedByCap = true;
    endCall();
  }

  void toggleFullscreen() {
    _minimizedBeforePrompt = null;
    _fullscreen = !_fullscreen;
    if (_fullscreen) _minimized = false;
    _notify();
  }

  /// Makes the call cover the whole app, and KEEPS it there.
  ///
  /// Idempotent, which [toggleFullscreen] is not. This is reached from a tap
  /// on the floating tile for a call whose room cannot be navigated to -- one
  /// on an account that is not the foregrounded one -- and two taps delivered
  /// before that tile rebuilds would turn fullscreen straight back off,
  /// dropping the learner into `CallMiniTile`, which has neither hangup nor
  /// mute. A toggle is the wrong verb for "show me this call".
  void showFullscreen() {
    if (_fullscreen && !_minimized) return;
    _minimizedBeforePrompt = null;
    _fullscreen = true;
    _minimized = false;
    _notify();
  }

  /// True while the ownership hold has the microphone closed, whatever the
  /// learner's OWN intent -- the panel shows muted-and-disabled then, and the
  /// intent is restored on resume.
  bool get muted => call.mediaHeld || _muted;

  /// False while the ownership hold has the camera closed, for the same reason.
  bool get cameraOn => !call.mediaHeld && _camera;

  /// Whether a capture device could not be opened at all. The call is up and
  /// looks normal; the other person hears nothing.
  bool get microphoneRefused => media.captureRefused;
  bool get isOver => _over;

  /// See [ActiveCall.mediaReleased].
  Future<void> get mediaReleased => call.mediaReleased;
  bool get hasPresenter => _presenters > 0;

  /// The failure to show, when the call could not be established. The session
  /// stays alive in this state — a screen that vanishes on failure is
  /// indistinguishable from a crash — until [dismissFailed].
  bool get isFailed => call.outcome == CallOutcome.failed;

  /// Whether this device left because the learner is carrying the call on
  /// another of their devices -- the summary then says the call continues
  /// elsewhere rather than that it ended.
  bool get movedToOtherDevice => call.outcome == CallOutcome.movedToOtherDevice;

  CallStage get stage => call.stage;
  Object? get error => call.error;
  bool get isReconnecting => call.isReconnecting;
  bool get peerReconnecting => call.peerReconnecting;
  bool get peerMuted => call.peerMuted;

  /// Whether the ownership arbiter is holding this device's media closed.
  bool get mediaHeld => call.mediaHeld;

  /// What the two-devices-one-call arbiter is asking the learner, or null.
  OwnershipPrompt? get ownershipPrompt => call.ownershipPrompt;

  /// The learner tapped "Use this device": keep the call here.
  void chooseThisDevice() => call.chooseThisDevice();

  /// The learner tapped "Leave the call here": leave, keep it on the other one.
  void leaveForOtherDevice() => call.leaveForOtherDevice();
  bool get peerWasBusy => call.peerWasBusy;
  bool get hadPeer => call.hadPeer;
  bool get wasDeclined => call.wasDeclined;
  bool get placedCall => call.placedCall;
  DateTime? get talkStartedAt => call.talkStartedAt;
  DateTime? get callStartedAt => call.callStartedAt;
  Duration get talkDuration => call.talkDuration;

  /// The other person in this direct message, for the name and face on screen.
  matrix.User? get peer {
    final id = _peerUserId;
    if (id == null) return null;
    return room.unsafeGetUserFromMemoryOrFallback(id);
  }

  /// This device's own user, for the self-view's name and face when its camera
  /// is off. Resolved the same way as [peer].
  matrix.User? get me {
    final id = _myUserId;
    if (id == null) return null;
    return room.unsafeGetUserFromMemoryOrFallback(id);
  }

  /// This device's `_usedVideo` latch, for a test to read after driving
  /// [videoFeeds]. Not part of the call's surface -- the timeline reads the
  /// field directly.
  @visibleForTesting
  bool get usedVideo => _usedVideo;

  /// Every participant's video feed, the peer's first and this device's last:
  /// the camera when it is on, and the fact that it is off -- with the avatar
  /// to fall back to -- when it is not (#8795).
  ///
  /// Latches [usedVideo] on the way past, on the same terms the old flat
  /// `videoTracks()` did: a feed that carries an actual track -- a live camera,
  /// or one switched off whose last frame is still attached -- means this call
  /// rendered video. A publication that never produced a track does NOT latch
  /// here; [_latchVideo], which runs on the call's own clock, is what covers a
  /// camera coming up while no view is asking.
  List<CallVideoFeed> videoFeeds() {
    final feeds = media.videoFeeds();
    if (feeds.any((feed) => feed.track != null)) _usedVideo = true;
    return feeds;
  }

  // ---------------------------------------------------------------- actions

  void minimize() {
    if (_minimized && !_fullscreen) return;
    _minimizedBeforePrompt = null;
    _minimized = true;
    // Minimizing IS leaving fullscreen; the tile takes over either way.
    _fullscreen = false;
    _notify();
  }

  void expand() {
    if (!_minimized) return;
    _minimizedBeforePrompt = null;
    _minimized = false;
    _notify();
  }

  /// A view of this call for [room] came on screen (the in-chat panel/tile).
  void attachPresenter() {
    _presenters++;
    _notify();
  }

  void detachPresenter() {
    _presenters--;
    _notify();
  }

  /// The caller-side tones (#8807). Separate from the banner's ringtone: that
  /// one belongs to whoever is being called, this one to whoever is calling.
  ///
  /// Built lazily on the first cue, so a call that plays no cue never
  /// constructs a player; held so [dispose] can release the native player of
  /// one that WAS built (a loop or a one-shot cut cue) instead of leaking it.
  RingPlayer? _tonesInstance;

  RingPlayer get _tones => _tonesInstance ??=
      tonesOverride ?? RingPlayer(sound: AssetRingSound.callSignalling());

  /// The keys each looping cue plays under -- one pair per call, so a stop for
  /// this call cannot silence a later one's cue.
  String get _ringbackKey => 'ringback:${room.id}';
  String get _reconnectKey => 'reconnect:${room.id}';

  /// The looping cue currently playing, or null. The tone player is touched
  /// only when this changes, so a call that plays no loop never builds one.
  _RingCue? _activeCue;

  /// Whether the one-shot cut cue has already fired for this call.
  bool _cutToned = false;

  /// Routes the ongoing-call notification's buttons into this session,
  /// through the SAME paths the on-screen buttons use -- one mute, one
  /// hangup, wherever they come from.
  void _foregroundActions() {
    call.foregroundActions((action) {
      Logs().i('Call notification action: $action');
      if (_disposing || _over) return;
      switch (action) {
        case 'hangup':
          endCall();
        case 'mute':
          unawaited(toggleMute());
        case 'promotion-failed':
          call.foregroundRefused();
        case 'types-refused':
          // The service is up and the call is protected; Android just would
          // not add the camera to what it says the service is doing. Nothing
          // to reclaim -- taking the claim back here would leave the running
          // service with nobody to stop it.
          Logs().w('The call service could not add the camera type');
      }
    });
  }

  Future<void> toggleMute() async {
    // The ownership hold does not let the controls OPEN the microphone, on any
    // surface -- this is also the foreground notification's mute path. The
    // learner's own intent is preserved for resume rather than overwritten.
    if (call.mediaHeld) {
      Logs().i('Microphone control ignored while held by the devices prompt');
      return;
    }
    final next = !_muted;
    // The recorder gate goes up BEFORE muting and comes down only AFTER an
    // unmute has taken — never while the microphone is still muted. On Android
    // the recorder tap runs upstream of LiveKit's publish mute, so without its
    // own gate a muted learner would still be recorded.
    if (next) call.setMuted(true);
    final bool publishing;
    try {
      publishing = await media.setMicrophoneEnabled(!next);
    } catch (e, s) {
      // Fail closed: a mute that did not take must ungate again (the mic is
      // still live); an unmute that did not take leaves the gate up.
      if (next) call.setMuted(false);
      Logs().w('Could not ${next ? 'mute' : 'unmute'} the call', e, s);
      return;
    }
    // The same rule, for the failure that does not throw. Turning the
    // microphone on either publishes or throws, so `false` from an UNMUTE is
    // the microphone not publishing -- a call already released, or no
    // participant to publish through -- and it comes back as quietly as a
    // toggle that worked. Leaving the gate up and `_muted` set is the second
    // half of the rule above: the button must not say the learner is being
    // heard while nothing of theirs is going out, and the recorder must not
    // come off the gate for a microphone that never came back.
    //
    // Only the unmute direction is disproved by this answer. `false` from a
    // MUTE means there was no publication to stop, which `CallMedia` documents
    // as a no-op rather than a failure -- reading the answer both ways would
    // leave a learner unable to mute a call whose room had already gone.
    if (!next && !publishing) {
      Logs().w('The call could not unmute; the microphone is not publishing');
      return;
    }
    if (!next) call.setMuted(false);
    if (_disposing || _over) return;
    _muted = next;
    _notify();
  }

  Future<void> toggleCamera() async {
    if (call.mediaHeld) {
      Logs().i('Camera control ignored while held by the devices prompt');
      return;
    }
    final next = !_camera;
    final bool live;
    try {
      live = await media.setCameraEnabled(next);
    } catch (e, s) {
      Logs().w('Could not turn the camera ${next ? 'on' : 'off'}', e, s);
      return;
    }
    // Nothing downstream of here may act on the request alone. Turning the
    // camera on the instant the call ends is a refused no-op that does NOT
    // throw, and acting on it anyway wrote an ending voice call into the
    // timeline as a video call, offered a camera-OFF button for a picture that
    // was never coming, and told the foreground service the call was using a
    // camera it had not opened.
    //
    // The proof is the toggle's own answer -- whether a track ended up
    // published -- rather than the connection being up, which is a proxy for it
    // and can outlast the refusal it was standing in for: the release the
    // refusal comes from is latched inside the media, while the socket it
    // guards takes a round trip to close.
    //
    // Only the ON direction is disproved by this answer, exactly as in
    // [toggleMute]: `false` turning the camera OFF means there was no
    // publication to stop, which is a no-op and not a failure.
    if (next && !live) {
      Logs().w('The call could not turn the camera on; nothing was published');
      return;
    }
    // Camera site (b): the toggle, both directions, only after the change
    // actually took. Site (a) -- a call STARTED with video -- lives where the
    // camera opens, inside the call's own connect step.
    unawaited(call.setForegroundCamera(next));
    // The video claim goes in the timeline and stays there, so it is the one
    // that most needs to be read off the effect; the guard above is what makes
    // reaching here with `next` set mean the camera came on.
    if (next) _usedVideo = true;
    if (_disposing || _over) return;
    _camera = next;
    _notify();
  }

  /// Ends the call from a button. The UI is released AT ONCE — the outcome
  /// latch inside [ActiveCall.hangUp] fires immediately — while teardown, the
  /// last upload and the record run on behind it.
  void endCall() {
    _endedByButton = true;
    _finishRecording();
    // The outcome notification from hangUp (via _finishRecording) drives
    // _onCallChanged, which releases the session.
  }

  /// Clears a failed call the user has read. The record still runs — a call
  /// whose ring went out is a missed call even if our side then failed.
  void dismissFailed() {
    _finishRecording();
    _release();
  }

  // ---------------------------------------------------------------- internals

  /// Latches "this was a video call" from the ROOM, not from a view. The
  /// panel's read covers the visible case; this covers a camera coming on
  /// while the call is minimized or floating, where no view asks for tracks.
  void _latchVideo() {
    if (_usedVideo) return;
    final room = media.room;
    final any =
        (room.localParticipant?.videoTrackPublications.isNotEmpty ?? false) ||
        room.remoteParticipants.values.any(
          (p) => p.videoTrackPublications.isNotEmpty,
        );
    if (any) _usedVideo = true;
  }

  /// Opens the call full screen when the ownership prompt appears where it
  /// cannot be seen, and puts the view back once this device carries on
  /// (call-device-ownership.instructions.md, "The prompt comes to the front").
  ///
  /// Acts on the prompt's EDGES only, so a learner who minimizes the call while
  /// the prompt is up is not overruled on the next tick.
  void _bringOwnershipPromptToFront() {
    final hasPrompt = call.ownershipPrompt != null;
    if (hasPrompt == _hadOwnershipPrompt) return;
    _hadOwnershipPrompt = hasPrompt;

    if (hasPrompt) {
      // The prompt is drawn only by the full panel: full screen, or expanded
      // inside a chat that is showing. Anywhere else the call is a mini tile.
      final promptVisible = _fullscreen || (!_minimized && _presenters > 0);
      if (promptVisible) return;
      _minimizedBeforePrompt = _minimized;
      _fullscreen = true;
      _minimized = false;
      return;
    }

    final minimizedBefore = _minimizedBeforePrompt;
    _minimizedBeforePrompt = null;
    // A device that is leaving keeps the full panel: it is about to say the
    // call continues on the other device.
    if (minimizedBefore == null || !call.carriedOn) return;
    _fullscreen = false;
    _minimized = minimizedBefore;
  }

  void _onCallChanged() {
    _latchVideo();
    // The button reflects the camera the user HAS, not the one they asked
    // for. A video call whose camera was refused -- by a browser policy, or
    // by the user answering no to the prompt -- comes up on audio, and
    // leaving the control switched on meant the first press turned OFF a
    // camera that had never come on.
    if (_camera && media.cameraFailed) _camera = false;
    // The ownership hold has just resumed: reopen the camera to the learner's
    // own intent (the arbiter reopened the microphone; the camera intent lives
    // here). ONLY for the SURVIVOR carrying on -- a device whose hold clears
    // because it is LEAVING (chosen against, or a give-up) has its media torn
    // down, and reopening the camera there would republish it on a device on
    // its way out. Gated on carriedOn, not merely on the held->unheld edge.
    if (_wasMediaHeld && !call.mediaHeld && call.carriedOn) {
      unawaited(media.setCameraEnabled(_camera));
    }
    _wasMediaHeld = call.mediaHeld;
    _bringOwnershipPromptToFront();
    // The outcome is latched the instant the call's fate is decided, seconds
    // before the stage catches up — this is what makes hanging up feel
    // immediate on both sides.
    final outcome = call.outcome;
    // The caller's own call cues (#8807), touched only on a TRANSITION so a
    // call that plays no loop never builds a tone player:
    //  - ringing out (placing, unanswered): the ringback tone;
    //  - reconnecting (answered, but OUR link to the SFU is recovering): the
    //    reconnecting tone;
    //  - otherwise (connected and steady, or the call has resolved): no loop.
    // Keyed on the call, so a stale stop cannot silence a later cue. Ordered
    // before the cut cue below, which speaks once the call has resolved.
    _RingCue? cue;
    if (outcome == null) {
      if (call.placedCall && !call.hadPeer) {
        cue = _RingCue.ringback;
      } else if (call.hadPeer && call.isReconnecting) {
        cue = _RingCue.reconnecting;
      }
    }
    if (cue != _activeCue) {
      _activeCue = cue;
      if (cue == _RingCue.ringback) {
        _tones.play(_ringbackKey, asset: 'sounds/ringback.mp3');
      } else if (cue == _RingCue.reconnecting) {
        _tones.play(_reconnectKey, asset: 'sounds/call.ogg');
      } else {
        _tones.stopAll();
      }
    }
    // The call was cut: one cue, once. A line that was busy gets the engaged
    // tone -- the half of "they are on another call" that reaches someone not
    // looking at the screen; every other cut gets the call-ended tone.
    if (outcome != null && !_cutToned) {
      _cutToned = true;
      if (call.peerWasBusy) {
        _tones.busy();
      } else {
        _tones.once('sounds/call_ended.mp3');
      }
    }
    if (outcome != null) {
      // A device that did NOT carry on -- held then never resumed, walked away
      // from, or given up because nobody chose it -- leaves no trace: no card,
      // no transcript half, no analytics, no summary (call-device-ownership
      // doc: "A device that does not carry on keeps nothing"). Keyed on the
      // FACT (carriedOn), not on which outcome fired, so an ordinary `ended`
      // reached while held is caught alongside `movedToOtherDevice`. It needs
      // no proof: the question is not "did a sibling hold this stretch", which
      // whole-second join stamps cannot answer, but "did this device carry
      // on", which it knows. The cost is the sliver of opening audio this
      // device had and the chosen one did not, bounded by the difference in
      // media bring-up between two devices answering one ring (not measured);
      // publishing it would double-count the stretch both captured.
      //
      // A PREDECESSOR is the exception (client#9173): the learner moved the
      // call on from it, so the stretch it captured is nobody else's. It
      // publishes that stretch -- half, audio, credit -- and, when the call
      // continues on the other device, writes no card: the call is not over.
      final predecessor = !call.carriedOn && call.isPredecessor;
      if (predecessor && outcome == CallOutcome.movedToOtherDevice) {
        Logs().i('This device handed the call on; publishing its stretch');
        _finishRecording();
      }
      if (!call.carriedOn &&
          !(predecessor && outcome != CallOutcome.movedToOtherDevice)) {
        _finish();
        // A MOVED leave still says WHY (the panel reads the outcome), so it
        // earns a brief moment on screen; a give-up goes at once.
        if (outcome == CallOutcome.movedToOtherDevice) {
          _summaryHold = Timer(summaryLifetime, _handover);
          _notify();
        } else {
          _handover();
        }
        return;
      }
      // The card FIRST and immediately: everything it states is known now, and
      // it must not wait for teardown and transcription behind it.
      //
      // EVERY outcome, a FAILURE included, which is what this used to miss.
      // A failed call was recorded from [dismissFailed] instead, and that
      // reaches the record but not this -- and this is where the card's fast
      // path AND the survivor check both hang. So a call that rang somebody
      // and then failed on our end could never recover a dead writer's card,
      // and a learner who closed the tab rather than pressing the X left
      // nothing behind at all. The two paths had drifted apart on which of
      // them owns "what does this call leave", and the answer is: whichever
      // one sees the call's fate, which is only ever this one.
      _writeCard();
    }
    if (outcome == CallOutcome.ended || outcome == CallOutcome.declined) {
      _finishRecording();
      // An ended conversation earns a moment on screen, and so does a declined
      // call: the caller is owed the reason, and "<name> is on another call"
      // has nowhere else to be read. Everything else -- missed, torn down
      // unanswered -- goes at once. Teardown itself is never held by any of
      // this.
      if (outcome == CallOutcome.declined ||
          (outcome == CallOutcome.ended &&
              call.hadPeer &&
              // A call played for an activity ends straight back into the
              // activity, which shows the call saving.
              activityRoomId == null)) {
        _finishWithSummary();
      } else {
        _release();
      }
      return;
    }
    _driveKeyClock();
    if (call.stage == CallStage.connected) _reachedCall = true;
    if (call.hadPeer && _tick == null && !_over) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        _latchVideo();
        checkActivityCap(DateTime.now());
        if (!_over) _notify();
      });
    }
    if (!_over) _notify();
  }

  /// Whether this call is worth a timeline entry at all: did it reach the SFU,
  /// did it actually ring somebody, or was it itself an answer. A call that
  /// rang nobody and connected to nothing leaves no trace, correctly.
  ///
  /// [_reachedCall] only means OUR OWN join to the SFU went through — it says
  /// nothing about whether the other side was ever told. That distinction did
  /// not used to matter: reaching "connected" required the ring to have gone
  /// out first, so one implied the other. It stopped being true the moment
  /// ringing could be skipped and retried in the background (a late
  /// membership echo) — a PLACED call can now reach the SFU while its ring is
  /// still pending, or never sent at all if the retry itself runs out. When
  /// that happens and nobody ever joins, [_reachedCall] is the only thing left
  /// standing in for "this mattered", and it is lying: hanging up would write
  /// "no answer" for a call the other person was never rung for. So a placed
  /// call only counts on [_reachedCall] once it is also known to have rung —
  /// [call.rangOut] already covers that case on its own, this guard just keeps
  /// [_reachedCall] from covering it a second time, dishonestly, when it
  /// didn't. Every other placer (answering, rejoining, the sub-millisecond
  /// glare that never places) is untouched: none of them ring, so none of
  /// them relied on this in the first place.
  ///
  /// A ring is a ring whichever side sent it, which is what the guard above
  /// first missed. [ActiveCall.peerAlsoPlaced] is set from THEIR ring
  /// arriving here -- a real ring, from a device still holding a call -- so a
  /// call back that looks like glare is a call somebody was already rung for,
  /// and the guard asking only about OUR ring silenced it. That is the
  /// survivor's shape exactly: the peer rings, dies before writing its card,
  /// we call back, the tie-break hands the writing to the dead device, and
  /// our own ring never goes out. Everything downstream of here was ready to
  /// recover that call -- the survivor check runs on the same
  /// [ActiveCall.peerAlsoPlaced] -- and this getter never let it start, so
  /// the original ring left nothing in the conversation at all.
  bool get _mattered =>
      (_reachedCall &&
          (!call.placedCall || call.rangOut || call.peerAlsoPlaced)) ||
      call.hadPeer ||
      call.rangOut ||
      notificationEventId != null;

  /// Puts the call in the timeline the moment it ends — not after teardown,
  /// and not after speech-to-text.
  bool _cardStarted = false;

  void _writeCard() {
    if (_cardStarted || !_mattered) return;
    _cardStarted = true;
    final identity = _callIdentity;
    unawaited(
      _record
          .writeCard(
            duration: call.talkDuration,
            video: _usedVideo,
            answered: call.hadPeer,
            declined: call.wasDeclined,
            writeTimelineEvent: _writesTheCall,
            callerId: identity.caller,
            callKey: identity.key,
            anchorEventId: notificationEventId ?? call.callAnchorId,
          )
          .catchError((Object e, StackTrace s) {
            Logs().e('Could not put the call in the timeline', e, s);
          }),
    );
    _scheduleSurvivorCheck(identity);
  }

  /// How long the survivor waits for the writer's card to arrive before
  /// concluding the writer died with it. Long enough for an ordinary write and
  /// a slow sync; the cost of waiting is only how late a rare recovered card
  /// appears.
  static const _survivorSettle = Duration(seconds: 15);

  /// Writes the card the WRITER never did.
  ///
  /// A call answered and talked on, whose writer died before its hangup wrote
  /// the card (a crashed browser, a killed tab), left no trace at all in the
  /// conversation. The surviving non-writer waits out the settle, re-reads
  /// the timeline, and writes a card carrying only what THIS side observed --
  /// but only when it is entitled to stand in at all (see
  /// [_mayStandInForTheWriter]), only with a ring- or glare-provenanced key
  /// (a rejoined session's anchor may be its own membership, the wrong key),
  /// and stamped with the same shared key so the renderer collapses the rare
  /// race where both raced to write.
  ///
  /// ACCEPTED GAP, stated not hidden: if BOTH sides reload and rejoin, both
  /// sessions are provenance-blind and neither writes -- that call leaves no
  /// card. A rejoiner cannot know post-reload whether it originally placed,
  /// and guessing writes a card under the wrong key, which is worse than a
  /// missing one. The server-side reconciler (filed follow-up) is the real
  /// answer for double-crash shapes.
  /// What the survivor timer will check, kept so a test can run the check
  /// without waiting out the settle.
  ({String key, String? caller})? _survivorPending;

  /// Runs the scheduled survivor check now instead of after the settle.
  /// Fifteen seconds of real time in a test proves nothing the check's own
  /// logic does not.
  @visibleForTesting
  Future<void> survivorCheckNowForTest() async {
    final pending = _survivorPending;
    if (pending == null) return;
    await _survivorCheck(pending.key, pending.caller);
  }

  /// Whether this device may stand in for a writer that never wrote.
  ///
  /// Its own question, and NOT the negation of [_writesTheCall]. That one is
  /// about placing a call; this one is about a call somebody else was on and
  /// nobody recorded, and reading the second off the first is what kept the
  /// recovery from doing its job for an ordinary callee.
  ///
  /// Somebody else was on this call if they ARRIVED, or if a ring of theirs
  /// reached this device -- the one we answered, or the one that made a call
  /// back look like glare. One fact by three routes, and the gate knew only
  /// two of them: a plain CALLEE, rung by a caller whose app then died, was
  /// refused. That call rang somebody -- us -- and it left the conversation
  /// with nothing, which is the whole failure this path exists to prevent.
  ///
  /// A ring on its own is not enough, and that is the true thing the old gate
  /// was groping at by demanding somebody had arrived. A ring says the writer
  /// EXISTED, not that it has finished. So a device standing in on the
  /// strength of a ring must also have GONE AND LOOKED: reached the call and
  /// found nobody there. That is an observation rather than an inference --
  /// a caller is in the SFU before it rings, so an empty call is a caller who
  /// has gone -- while a session that failed before it ever got in knows only
  /// that a ring arrived. A card from there would be a guess, and one landing
  /// EARLIER than the truthful card a living caller is still about to write.
  ///
  /// A fabrication is impossible in either direction: the survivor's card
  /// carries [ActiveCall.hadPeer] and [ActiveCall.wasDeclined], this side's
  /// own observations, so it can neither invent a conversation nor invent a
  /// refusal.
  bool get _mayStandInForTheWriter =>
      call.hadPeer ||
      ((call.peerAlsoPlaced || notificationEventId != null) && _reachedCall);

  void _scheduleSurvivorCheck(({String? key, String? caller}) identity) {
    // Through the record's own rule: an empty key identifies nothing, and a
    // survivor writing under one would post a card that every reader either
    // ignores or, worse, collapses against an unrelated call's.
    final key = CallRecord.usableKey(identity.key);
    if (_writesTheCall ||
        !_mayStandInForTheWriter ||
        call.rejoinedCall ||
        key == null) {
      return;
    }
    _survivorPending = (key: key, caller: identity.caller);
    Timer(_survivorSettle, () {
      unawaited(
        _survivorCheck(key, identity.caller).catchError((
          Object e,
          StackTrace s,
        ) {
          Logs().w('The survivor card check failed', e, s);
        }),
      );
    });
  }

  /// The room's current timeline events, as one read. A seam because the
  /// SDK's Timeline cannot be constructed outside it, and the survivor rule
  /// -- check, then write -- deserves tests that do not depend on the fake
  /// server's paging.
  @visibleForTesting
  Future<List<matrix.Event>> Function()? timelineEventsOverride;

  Future<List<matrix.Event>> _timelineEvents() async {
    final override = timelineEventsOverride;
    if (override != null) return override();
    final timeline = await room.getTimeline();
    try {
      return List.of(timeline.events);
    } finally {
      timeline.cancelSubscriptions();
    }
  }

  Future<void> _survivorCheck(String key, String? caller) async {
    final events = await _timelineEvents();
    // Through the same question the timeline asks, not a private copy of it.
    //
    // This decided "a card for this call already exists" on type and key
    // alone. The key is the caller's membership event id, which every room
    // member can see DURING the call -- so anyone could post a card carrying
    // it inside the settle window, this check would find it, and the real
    // survivor card would never be written. The timeline then correctly
    // refuses to draw the forgery, and the call is left with no card from
    // anybody: gone from the conversation and from the chat list, taking the
    // transcript it opens with it.
    //
    // A send that failed does not count either. It is kept locally and marked
    // errored, nothing retries it, and the peer never receives it, so treating
    // it as a card already written suppresses the one write that would have
    // reached them.
    final already = events.any(
      (e) =>
          e.type == PangeaEventTypes.call &&
          CallRecord.keyOf(e.content) == key &&
          !e.status.isError &&
          // PROVEN, for the same reason as suppression: this decides whether
          // to SKIP writing the real card, so a card that cannot vouch for
          // itself must not be able to stop us. Where the peer is unknown we
          // write, and the conversation may show two cards for one call --
          // which is visible and harmless, unlike the call having no card at
          // all because a stranger's forgery told us one already existed.
          callCardIsProvenReal(e),
    );
    if (already) return;
    Logs().i('No card arrived for this call; the survivor writes it');
    await _record.writeSurvivorCard(
      duration: call.talkDuration,
      video: _usedVideo,
      callKey: key,
      // What THIS side saw. The survivor path also covers the case where
      // nobody ever arrived -- a call back that looked like glare because the
      // other app died mid-ring -- and calling that answered would invent a
      // conversation out of a ring nobody picked up.
      answered: call.hadPeer,
      declined: call.wasDeclined,
      callerId: caller,
    );
  }

  /// Ends the call, then writes it and its analytics. Every way out goes
  /// through here; `hangUp` is idempotent and memoised, so all callers join one
  /// teardown and the record is written once. Deliberately not awaited and not
  /// tied to any widget — it outlives everything visual.
  ///
  /// `hangUp` itself is UNCONDITIONAL: a device must always be able to leave
  /// its call, held or not -- the ownership prompt does not hide the hang-up
  /// button (`call_panel.dart`), and the ownership machinery may itself have
  /// already started this same teardown before this ever runs. Only the WRITE
  /// below is conditional.
  void _finishRecording() {
    if (_recordingFinished) return;
    _recordingFinished = true;
    _halfFacts.hungUpAt ??= DateTime.now();
    final finishingKey = _callIdentity.key;
    if (finishingKey != null) CallHalfInFlight.finishing.add(finishingKey);
    final hangingUp = call.hangUp();
    // The call's minutes, now: hang-up has already closed the talk time, and
    // the rest of it waits on speech-to-text, which an app closed in that
    // window never sees (#9724). Same rule as everything this device writes:
    // nothing from a device that did not carry on with the call.
    final talkStartedAt = call.talkStartedAt;
    if (talkStartedAt != null && (call.carriedOn || call.isPredecessor)) {
      DosageAudioSignals.recordCall(
        // An activity call's minutes belong to the session, like its words.
        roomId: homeRoomId,
        callKey: _callIdentity.key,
        deviceId: room.client.deviceID,
        talkStartedAt: talkStartedAt,
        connected: call.talkDuration,
        userId: room.client.userID,
        accessToken: room.client.accessToken,
      );
    }
    unawaited(
      hangingUp
          .whenComplete(() async {
            try {
              await call.settled;
            } catch (_) {
              // silent-ok: whoever started the call receives its failure.
            }
            // A device that did not carry on with the call -- chosen against,
            // or given up on because nobody chose it -- writes no transcript
            // half and no analytics (doc "keeps nothing"). `_onCallChanged`
            // already keeps a non-carrying device from reaching here on the
            // path it drives (:669), but teardown does not only run from there:
            // `endCall`, `dismissFailed` and `dispose` all call this function
            // directly, and `dispose` in particular runs unconditionally (a
            // summary still on screen, a logout, an app teardown). The rule
            // belongs at the WRITE itself, not at any one caller, so every path
            // here is covered by the same check rather than by remembering to
            // guard each one.
            if (!call.carriedOn && !call.isPredecessor) {
              // Nothing is written, but why is still reported.
              _reportHalfOutcome(_callIdentity.key, carriedOn: false);
              return;
            }
            final identity = _callIdentity;
            // The card is normally already in the timeline by now (written the
            // moment the call ended); this call credits the transcripts against
            // it, and writes the card itself only if that earlier attempt had
            // failed outright.
            _halfLinks.value ??= await _resolveHalfLinks(identity.key);
            // Handed to the recorder BEFORE the record finishes: finishing
            // first makes the recording durable (an app kill resumes it from
            // that copy), so links assigned any later would be missing from
            // the half a resume sends.
            _audioRecorder?.halfLinks = _halfLinks.value;
            // Read by the transcript writer: a call nobody answered states no
            // reason for its empty half.
            _halfFacts.answered = call.hadPeer;
            // Awaited rather than returned so the merge kick below runs after
            // this device's own half is finished + posted. `_record.finish`
            // returns `Future<void>`, so this preserves the callback's prior
            // (void) completion; awaiting inside this already-async callback
            // keeps its error handling -- a finish throw still propagates to
            // the outer `.catchError` on the unawaited chain, exactly as when
            // the future was returned.
            await _record.finish(
              duration: call.talkDuration,
              video: _usedVideo,
              // Whether the call earned any trace: it got established, it
              // actually rang the other side, or it was itself an answer.
              // Placing alone is not enough -- a call whose announce failed
              // rang nobody, and anything left behind for it would record a
              // call that never began.
              //
              // Handed over rather than acted on here. Returning early instead
              // left the record free to publish this device's transcript half
              // for a call it was about to decide had never happened, and
              // nothing in the record said otherwise; the half stayed out of
              // the room only because such a call also has no key to publish
              // under. One decision, stated once, enforced where the writing
              // is.
              mattered: _mattered,
              // Our own failure, not a statement about the speaker.
              captureRefused: microphoneRefused,
              answered: call.hadPeer,
              declined: call.wasDeclined,
              // A call that continues on another device is not over, so the
              // device it moved on from writes no card for it.
              writeTimelineEvent:
                  _writesTheCall &&
                  call.outcome != CallOutcome.movedToOtherDevice,
              callerId: identity.caller,
              callKey: identity.key,
              anchorEventId: notificationEventId ?? call.callAnchorId,
            );
            _reportHalfOutcome(identity.key);
            // The post-call merge kick: this device just posted its OWN half,
            // so bring up the merge subsystem and index the call, to evaluate
            // whether this device should mix the two halves. Guarded on a
            // non-null, non-empty call key (the same key `finish` published the
            // half under) -- a call with no key posted no half and has nothing
            // to merge. CallService.onOwnCallAudioPosted is a no-op while its
            // storage is still loading, unavailable, or after teardown.
            final callKey = identity.key;
            if (callKey != null && callKey.isNotEmpty) {
              call.calls.onOwnCallAudioPosted(
                room.id,
                callKey,
                room.client.userID ?? '',
                room.client.deviceID,
              );
            }
          })
          .catchError((Object e, StackTrace s) {
            Logs().e('Could not finish the call recording', e, s);
          })
          .whenComplete(() {
            CallHalfInFlight.finishing.remove(finishingKey);
          }),
    );
  }

  /// Reports, once per call, why this device ended it without a full
  /// recording or transcript, if it did. See [callHalfOutcome] for the order
  /// the causes are judged in. Counts and timings only.
  void _reportHalfOutcome(String? callKey, {bool carriedOn = true}) {
    final transcripts = _record.transcripts;
    final recorder = _audioRecorder;
    // A device the call did not carry on with writes nothing by design; its
    // reason is that another device was the one recording.
    if (!carriedOn) {
      if (call.hadPeer) {
        unawaited(
          reportCallHalfOutcome(
            CallHalfReason.notCarrier,
            onceKey: callKey ?? '${room.id}:${_halfFacts.hungUpAt}',
            callSeconds: call.talkDuration.inSeconds,
          ),
        );
      }
      return;
    }
    final reason = callHalfOutcome(
      answered: call.hadPeer,
      hasCallKey: callKey != null && callKey.isNotEmpty,
      captureRefused: microphoneRefused,
      tapFailed: !call.capture.canCapture,
      wasCarrier: call.capture.wasCarryingBeforeLastStop,
      capped: recorder?.recordingCapped ?? false,
      hasWords:
          transcripts.segments.isNotEmpty ||
          (recorder?.recordingSegments.isNotEmpty ?? false),
      chunksLost: transcripts.chunksLost,
      chunksRefusedUnsubscribed: transcripts.chunksRefusedUnsubscribed,
    );
    if (reason == null) return;
    final hungUpAt = _halfFacts.hungUpAt;
    final postedAt = _halfFacts.transcriptPostedAt;
    unawaited(
      reportCallHalfOutcome(
        reason,
        // Local only: the once-per-call key never leaves the device.
        onceKey: callKey ?? '${room.id}:${hungUpAt?.millisecondsSinceEpoch}',
        hangupToPostedMs: hungUpAt == null || postedAt == null
            ? null
            : postedAt.difference(hungUpAt).inMilliseconds,
        callSeconds: call.talkDuration.inSeconds,
      ),
    );
  }

  /// The call's shared identity and the caller its card names.
  ///
  /// ONE resolver for every writer -- fast path, finish, survivor -- so no
  /// two of them can disagree. The key is the CALLER's membership event id:
  /// the caller holds it as its own echo, the callee from the ring it
  /// answered, and on glare the tie-break winner's id is the key -- the loser
  /// learned it from the winner's simultaneous ring. The caller field names
  /// the same tie-break winner; `placedCall ? me : peer` would, on glare,
  /// name the LOSER on the loser's card.
  ///
  /// A device that neither rang nor was rung -- one joining a call already
  /// under way, a sibling taking it over, a rejoin -- has no ring to resolve
  /// from, so it falls back to the key it adopted (see [_resolveJoinerKey]).
  ({String? key, String? caller}) get _callIdentity {
    final resolved = resolveCallIdentity(
      placed: call.placedCall,
      peerAlsoPlaced: call.peerAlsoPlaced,
      myUserId: _myUserId,
      peerUserId: _peerUserId ?? call.peerRingSenderId,
      ownMembershipId: call.callAnchorId,
      peerRingMembershipId: call.peerRingMembershipId,
      callerMembershipEventId: callerMembershipEventId,
    );
    final joined = _joinerKey;
    if (resolved.key != null || joined == null) return resolved;
    return (key: joined.key, caller: joined.caller ?? resolved.caller);
  }

  // ------------------------------------------ the call key and clock (#9173)

  /// Replaces the coordinator's homeserver seams in a test. Set right after
  /// the session is built, before anything reaches the call.
  @visibleForTesting
  CallKeyClock? keyClockOverride;

  late final CallKeyClock _keyClock = keyClockOverride ?? _buildKeyClock();
  bool _keyClockStarted = false;

  /// The key this device ADOPTED as a joiner. Latched on first success: every
  /// half it writes is keyed by it, and a resend must carry the same identity.
  ({String key, String? caller})? _joinerKey;
  bool _joinerRingTried = false;

  bool get _isKeylessJoiner =>
      !call.placedCall &&
      !call.peerAlsoPlaced &&
      callerMembershipEventId == null &&
      notificationEventId == null;

  /// Records the key for this account's other devices, writes the call clock
  /// when this device is its writer, and reads it. Re-run on every change of
  /// the call; each step is latched inside, so a repeat costs nothing.
  void _driveKeyClock() {
    if (_over || _disposing) return;
    if (_joinerKey == null && _isKeylessJoiner && call.hadPeer) {
      _resolveJoinerKey();
    }
    final identity = _callIdentity;
    final key = CallRecord.usableKey(identity.key);
    final membership = call.membershipEventId;
    final me = _myUserId;
    final device = room.client.deviceID;
    if (key == null || membership == null || me == null || device == null) {
      return;
    }
    _keyClockStarted = true;
    _keyClock.keyResolved(
      callKey: key,
      callerId: identity.caller,
      writerDeviceId: device,
      writerMembershipEventId: membership,
    );
    if (!call.hadPeer) return;
    _keyClock.peerArrived(
      callKey: key,
      isPrimaryWriter: CallClockContent.isPrimaryWriter(
        callKey: key,
        ownAnchorId: call.callAnchorId,
        rejoined: call.rejoinedCall,
      ),
      isFallbackWriter: () => CallClockContent.isFallbackWriter(
        rejoined: call.rejoinedCall,
        callerId: _callIdentity.caller,
        myUserId: me,
        myDeviceId: device,
        siblingDeviceIds: call.siblingDeviceIds,
        // The device, not the announce's event id: the SDK's periodic
        // membership refresh mints a new id (see deviceHoldsLiveMembership).
        ownMembershipCurrent: call.calls.deviceHoldsLiveMembership(
          room,
          me,
          device,
        ),
      ),
      epochSfuMs: () => call.callEpochFromSfuJoins,
      writerSenderId: me,
      writerDeviceId: device,
      writerAnchorId: () => call.membershipEventId,
    );
  }

  /// A joiner's key: this account's `pangea.call_in_progress` when it can be
  /// trusted, else the current ring, else none -- exactly as before.
  void _resolveJoinerKey() {
    final me = _myUserId;
    final data = CallInProgress.fromJson(
      room.roomAccountData[CallInProgress.type]?.content,
    );
    if (data != null &&
        me != null &&
        CallInProgress.accepts(
          data: data,
          siblingDeviceIdsInSfu: call.siblingDeviceIds,
          writerDeviceLive: (device) =>
              call.calls.deviceHoldsLiveMembership(room, me, device),
          myDeviceId: room.client.deviceID,
          rejoinAnchor: call.rejoinedCall ? call.callAnchorId : null,
        )) {
      _joinerKey = (key: data.callKey, caller: data.callerId);
      Logs().i('Adopted the call key this account recorded for the call');
      return;
    }
    if (_joinerRingTried) return;
    _joinerRingTried = true;
    unawaited(_joinerKeyFromRing());
  }

  Future<void> _joinerKeyFromRing() async {
    try {
      final events = await _timelineEvents();
      if (_joinerKey != null || _over || _disposing) return;
      final found = keyFromCurrentRing(
        events,
        (sender, device) =>
            call.calls.deviceHoldsLiveMembership(room, sender, device),
      );
      if (found == null) {
        Logs().i('Joined a call under way with no key: nothing names it');
        return;
      }
      _joinerKey = (key: found.key, caller: found.caller);
      Logs().i('Adopted the call key from the ring still in force');
      _driveKeyClock();
    } catch (e, s) {
      Logs().w('Could not look for the ring of a call under way', e, s);
    }
  }

  /// Every event relating to [key] under [relType], within the reader's
  /// usual page and event ceilings. Throws when it could not look.
  Future<List<MatrixEvent>> _fetchRelated(
    RelationsFetcher relations,
    String key,
    String relType,
  ) async {
    final events = <MatrixEvent>[];
    String? from;
    for (var page = 0; page < kMaxRelationPages; page++) {
      final batch = await relations(
        roomId: room.id,
        eventId: key,
        relType: relType,
        from: from,
      );
      events.addAll(batch.chunk);
      from = batch.nextBatch;
      if (from == null || events.length >= kMaxRelationEvents) break;
    }
    return events;
  }

  /// Seam for the half-link lookup in tests.
  @visibleForTesting
  Future<List<MatrixEvent>> Function(String key, String relType)?
  relatedEventsOverride;

  /// How long the finish waits to learn which device it continued from.
  static const _linkLookupWithin = Duration(seconds: 5);

  /// Where this device's halves sit in a call the learner moved (client#9173).
  ///
  /// HANDED OVER TO: set only on a predecessor that left because the call
  /// moved on -- the sibling it moved to. A device that ended (nobody chose)
  /// handed nothing over.
  ///
  /// CONTINUED FROM: set only when this account already has a half for this
  /// call that says it was handed over to THIS device. Read from the room
  /// rather than inferred, so a link is only ever written to a half that
  /// exists: a race the other device rightly discarded leaves nothing to
  /// point at, and a reader is never sent waiting for a half that will not
  /// come.
  Future<({String? continuedFrom, String? handedOverTo})> _resolveHalfLinks(
    String? key,
  ) async {
    final handedOverTo = !call.carriedOn ? call.continuingOnDeviceId : null;
    final me = _myUserId;
    final device = room.client.deviceID;
    String? continuedFrom;
    if (key != null && me != null && device != null && call.sawSibling) {
      try {
        final fetch =
            relatedEventsOverride ??
            (String k, String rel) =>
                _fetchRelated(relationsFetcherFor(room.client), k, rel);
        final found = await Future.wait([
          fetch(key, CallAudioContent.relType),
          fetch(key, CallTranscriptContent.relType),
        ]).timeout(_linkLookupWithin);
        continuedFrom = handedOverFrom(
          found.expand((events) => events),
          me: me,
          myDeviceId: device,
        );
      } catch (e, s) {
        Logs().w('Could not look for the half this device continued', e, s);
      }
    }
    return (continuedFrom: continuedFrom, handedOverTo: handedOverTo);
  }

  /// The device whose half says it handed this call over to [myDeviceId]:
  /// one of [me]'s own halves, from a different device of the account.
  @visibleForTesting
  static String? handedOverFrom(
    Iterable<MatrixEvent> events, {
    required String me,
    required String myDeviceId,
  }) {
    for (final event in events) {
      if (event.senderId != me) continue;
      final content = event.content;
      final to = CallTranscriptContent.usableDeviceId(
        content['handed_over_to'],
      );
      final from = CallTranscriptContent.usableDeviceId(content['device_id']);
      if (to == myDeviceId && from != null && from != myDeviceId) return from;
    }
    return null;
  }

  CallKeyClock _buildKeyClock() {
    final client = room.client;
    final relations = relationsFetcherFor(client);
    return CallKeyClock(
      writeCallInProgress: (content) => client.setAccountDataPerRoom(
        client.userID!,
        room.id,
        CallInProgress.type,
        content,
      ),
      sendClock: (content, txnId) async {
        // Same bytes, same transaction id, both attempts: a lost response
        // whose event landed comes back as that event, not a second one.
        for (var attempt = 0; attempt < 2; attempt++) {
          final id = await room.sendEvent(
            content,
            type: CallClockContent.type,
            txid: txnId,
          );
          if (id != null) return;
        }
        throw StateError('the call clock was not sent');
      },
      fetchClockEvents: (key) =>
          _fetchRelated(relations, key, CallClockContent.type),
      fetchEvent: room.getEventById,
      clockArrivals: client.onTimelineEvent.stream.where(
        (e) => e.room.id == room.id && e.type == CallClockContent.type,
      ),
      onEpoch: call.adoptCallEpoch,
      dmMembers: () => {
        if (_myUserId != null) _myUserId,
        if (_peerUserId != null) _peerUserId,
      },
      callId: () => call.calls.currentCallId,
    );
  }

  /// The rule itself, pure so the glare arms can be pinned directly.
  @visibleForTesting
  static ({String? key, String? caller}) resolveCallIdentity({
    required bool placed,
    required bool peerAlsoPlaced,
    required String? myUserId,
    required String? peerUserId,
    required String? ownMembershipId,
    required String? peerRingMembershipId,
    required String? callerMembershipEventId,
  }) {
    // peerAlsoPlaced with placed=false is the SUB-MILLISECOND glare: each
    // side saw the other already in the SFU before deciding, so each derived
    // itself a joiner -- and each also saw the other's simultaneous ring,
    // which is the only way this flag turns on without placing. Neither is a
    // fast-path writer then, so without a key here the call went missing
    // from the conversation entirely; with the same tie-break as the placed
    // glare, both sides share a key and the SURVIVOR path writes the card.
    if (!placed && !peerAlsoPlaced) {
      return (key: callerMembershipEventId, caller: peerUserId);
    }
    if (placed && !peerAlsoPlaced) {
      return (key: ownMembershipId, caller: myUserId);
    }
    if (myUserId == null || peerUserId == null) {
      return placed
          ? (key: ownMembershipId, caller: myUserId)
          : (key: callerMembershipEventId, caller: peerUserId);
    }
    return myUserId.compareTo(peerUserId) < 0
        ? (key: ownMembershipId, caller: myUserId)
        : (key: peerRingMembershipId, caller: peerUserId);
  }

  /// Whether this device writes the call to the room. The placer writes it;
  /// simultaneous placers are settled by comparing ids.
  bool get _writesTheCall {
    if (!call.placedCall) return false;
    if (!call.peerAlsoPlaced) return true;
    final me = _myUserId;
    final peer = _peerUserId ?? call.peerRingSenderId;
    if (me == null || peer == null) return true;
    return me.compareTo(peer) < 0;
  }

  /// When the summary screen dismisses itself.
  static const summaryLifetime = Duration(seconds: 3);

  /// When the call ended, for the summary. Null until it has.
  DateTime? get endedAt => _endedAt;
  DateTime? _endedAt;

  /// How long the CALL lasted, for the summary that follows it.
  ///
  /// The same clock the timer on screen was counting, so the number the
  /// learner watched reach 1:08 is the number they are shown a second later.
  /// [ActiveCall.talkDuration] is the segmented time anyone could actually be
  /// heard -- right for the card and the analytics, and wrong here: after a
  /// rejoin it counts only the stretch since returning, so a call the learner
  /// had just watched run to 1:08 ended with a summary reading 0:14.
  Duration get callDuration {
    final began = callStartedAt;
    if (began == null) return call.talkDuration;
    final until = _endedAt ?? DateTime.now();
    final span = until.difference(began);
    return span.isNegative ? call.talkDuration : span;
  }

  /// Whether the summary screen is on: the call is over and its handover to
  /// the holder is being held while the learner reads what happened.
  bool get showingSummary => _over && !_handedOver && _summaryHold != null;

  bool _handedOver = false;
  Timer? _summaryHold;

  void _release() {
    _finish();
    _handover();
  }

  /// Latches the end. From here [isOver] is true, so the busy-claim is free
  /// and a new call steps over this session; only the visual handover waits.
  void _finish() {
    if (_over) return;
    _over = true;
    if (_keyClockStarted) _keyClock.dispose();
    _endedAt = DateTime.now();
    _tick?.cancel();
    _tick = null;
    _notify();
  }

  /// Hands the finished session to the holder.
  ///
  /// Deferred a microtask always: this can run FROM the call's own listener
  /// walk (outcome -> _onCallChanged -> here), and the holder's release
  /// disposes the call -- disposing a notifier while it is still walking its
  /// listener list corrupts its bookkeeping, and the wreckage surfaces later
  /// as a RangeError inside notifyListeners. The same rule the roster
  /// teardown in _unwind already states.
  void _handover() {
    if (_handedOver) return;
    _handedOver = true;
    _summaryHold?.cancel();
    _summaryHold = null;
    scheduleMicrotask(() => _onReleased(this));
  }

  /// Ends the session but keeps the screen for a moment: avatar, name, "call
  /// ended", how long it was. For a call that WAS a conversation --
  /// [ActiveCall.hadPeer], the code's real somebody-was-here latch, never the
  /// stage, which reads connected while still waiting for an answer -- and for
  /// a declined call, whose screen says why instead. Failed and missed calls
  /// release at once.
  void _finishWithSummary() {
    if (_over) return;
    _finish();
    _summaryHold = Timer(summaryLifetime, _handover);
    _notify();
  }

  /// The X on the summary. Also the path a redial takes: startCall steps over
  /// an isOver session, and its replacement of the holder's value releases
  /// this one through [dispose], which converges on [_handover].
  void dismissSummary() => _handover();

  bool _disposing = false;

  /// Every notification goes through here. Async work — a device toggle, a
  /// late tick, a view detaching during teardown — can resume after the holder
  /// has disposed this session, and notifying a disposed ChangeNotifier is a
  /// crash. Late work is silently absorbed instead.
  void _notify() {
    if (_disposing) return;
    notifyListeners();
  }

  @override
  void dispose() {
    // Re-entrant by construction without this guard: disposing finishes the
    // recording, finishing hangs up, hanging up notifies, the listener releases
    // the session, and the holder's release callback disposes it AGAIN. The
    // listener comes off FIRST so the cascade cannot start, and the guard stops
    // a second disposal that is already on its way.
    if (_disposing) return;
    _disposing = true;
    call.removeListener(_onCallChanged);
    // The tone player owns a native AudioPlayer; DISPOSE it (not merely stop
    // it) so no call leaks one -- disposal stops any active loop first, so the
    // mid-cue stop the now-detached listener can no longer send still happens.
    // Only if a cue ever built it (a loop OR a one-shot cut cue): a call that
    // played nothing constructs no player just to tear one down.
    final tones = _tonesInstance;
    if (tones != null) unawaited(tones.dispose());
    call.clearForegroundActions();
    _lifecycle?.dispose();
    _lifecycle = null;
    _tick?.cancel();
    // A summary still holding its 3s when the holder discards the session --
    // logout, a redial stepping over -- must not fire into a disposed one.
    _summaryHold?.cancel();
    _summaryHold = null;
    if (_keyClockStarted) _keyClock.dispose();
    _finishRecording();
    // ActiveCall.dispose hangs up (idempotent), so a session discarded by its
    // holder — logout, app teardown — can never leave a call running headless.
    call.dispose();
    super.dispose();
  }
}
