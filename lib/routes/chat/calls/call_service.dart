import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/expiring_storage_box.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_download.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merge_coordinator.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merged_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_breadcrumb.dart';
import 'package:fluffychat/routes/chat/calls/call_half_resume.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_timeouts.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_outbox.dart';
import 'package:fluffychat/routes/chat/calls/pangea_voip_delegate.dart';
import 'package:fluffychat/routes/chat/calls/rtc_focus.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Owns one account's MatrixRTC calling.
///
/// One per Client, mirroring how the other per-account services are held, because
/// the SDK's [VoIP] instance is per-client and its membership identifier is
/// per-instance — constructing a second one for the same account drops any call the
/// first was tracking.
class CallService {
  final Client client;
  final PangeaVoipDelegate delegate;
  final CallTokenRepo _tokens;
  final RtcFocusDiscovery _discovery;

  /// Where this device's own transcript halves wait when their hangup-time
  /// publish did not land, so a launch or foreground can replay them. Injected
  /// only in tests; left null otherwise so the default build constructs nothing
  /// here -- the durable store is created lazily inside the replay, which only
  /// runs when the feature is on.
  final CallTranscriptOutbox? _transcriptOutbox;

  /// Whether the recording-based transcript feature is on. Passed in from the
  /// construction site rather than read here, so this service -- unit-tested
  /// without a `.env` loaded -- never touches `dotenv`, and a test can exercise
  /// the replay directly. Off by default, so the replay is inert.
  final bool _recordingTranscriptEnabled;

  /// Finishes the call halves a killed or parked finish left on disk. Built
  /// lazily on the first replay (which only runs with the feature on); a test
  /// injects its own.
  CallHalfResumer? _halfResumer;

  /// How the outbox replay and the resume read the room. Injected only in
  /// tests; the real one asks the homeserver's relations endpoint.
  final RelationsFetcher? _relationsFetch;

  /// The account this service last saw signed in, so a sign-out can purge the
  /// recordings it left waiting even after the client has forgotten who it was.
  String? _lastUserId;

  /// The startup replay runs once, on the first sync after launch. A foreground
  /// replay (see `MatrixState.didChangeAppLifecycleState`) is not latched -- a
  /// half dropped this session must still be picked up when the app comes back.
  DateTime? _flushedPendingTranscriptsAt;

  /// One replay at a time: the first-sync and foreground triggers can land
  /// together, and a second concurrent pass would read the store mid-drain.
  bool _flushingTranscripts = false;

  VoIP? _voip;
  RtcFocus? _focus;
  Future<RtcFocus?>? _resolving;

  /// Holds a failed lookup for a moment so a retry does not become a flood.
  /// Cancelled on disposal — an untracked one would fire into a service the
  /// account has already logged out of.
  Timer? _focusRetry;

  /// Set before anything is torn down, so work already in flight can see it has
  /// nothing left to schedule.
  bool _disposed = false;

  /// Stops work that an account teardown has overtaken.
  ///
  /// Every await here is a place a logout can land, and resuming afterwards
  /// rebuilds the very things dispose has just released — above all the SDK's
  /// VoIP instance, whose listeners then outlive the client. Calling this after
  /// each await is what keeps that impossible, rather than remembering to check
  /// at the sites somebody happened to review.
  void _stopIfDisposed() {
    if (_disposed) {
      throw StateError('the call service was disposed');
    }
  }

  /// The session this device has joined, if any. One at a time: the SDK's
  /// membership is per-VoIP-instance, so a second concurrent call on the same
  /// account would overwrite the first's identity.
  GroupCallSession? _current;

  /// Claimed synchronously by [join] before its first await.
  ///
  /// Checking [_current] alone is check-then-act across three round-trips: two
  /// joins would both pass the check, both create sessions, and the second
  /// assignment would orphan the first — leaving a membership advertised that
  /// nothing holds a handle to.
  bool _joining = false;

  /// The room this account's one call claim is FOR.
  ///
  /// Busy means "in a call with somebody else". A ring from the room we are
  /// already calling is not somebody else -- it is the same conversation,
  /// arriving as glare when both people press call at the same moment -- and
  /// auto-declining it as busy hung up a call that was coming up perfectly
  /// well. Kept alongside the claim rather than derived, because it has to be
  /// answerable while the join is still in flight.
  String? _claimedRoomId;

  /// The in-flight retract, so concurrent callers await one attempt.
  Future<bool>? _retracting;

  /// The in-flight announce. Retracting waits for it, so a leave can never be
  /// sent before the join it is undoing.
  ///
  /// It carries the event id of the membership that enter published — and it
  /// is the future that RECORDS it, so anything that awaits this has the
  /// anchor in hand by the time the wait is over.
  ///
  /// Tagged with [_enteringOwner], the call that issued it, because an enter
  /// OUTLIVES its call: a slow one can still be in flight when the next call
  /// begins, and only its own call may adopt it. A call that finds an enter
  /// belonging to an EARLIER call does not wait on it and does not take its id
  /// — it publishes its own membership. See [announce].
  Future<String?>? _entering;

  /// The [_anchorOwner] of the call that started [_entering], or null when no
  /// enter is in flight. Cleared together with [_entering], the instant that
  /// future settles.
  int? _enteringOwner;

  /// Set when a leave was given up on. The session is released either way — a
  /// learner must not be locked out of calling by a failure they cannot see —
  /// but the caller is told, so a teardown that did not actually take the
  /// membership back is never recorded as clean.
  bool _abandonedMembership = false;

  /// The durable index behind the merge coordinator, constructed together with
  /// it in [_readyMergeCoordinator] on the first call-audio signal. Per-client
  /// (keyed off [Client.clientName]) so two accounts on one device never share a
  /// box. Its 30-day box TTL is only a secondary GC: the coordinator bounds the
  /// index off its own immutable `firstSeenAt` (7 days), which the box TTL must
  /// sit at or above. Null until the subsystem is first brought up.
  ExpiringStorageBox? _mergeIndex;

  /// This account's call-audio merge coordinator, or null until the first
  /// call-audio signal brings it up (see [_readyMergeCoordinator]). Once built
  /// it lives for the rest of the service's life (the account's).
  ///
  /// It is built LAZILY, not in the constructor, because building it constructs
  /// its GetStorage-backed [ExpiringStorageBox], and GetStorage schedules an
  /// init future on construction. CallService is constructed on any widget build
  /// that mounts the incoming-call banner (ringing UI), and doing that
  /// storage/timer work on every such build both wastes it on accounts that
  /// never record a call and leaves a pending timer that fails widget tests. So
  /// the subsystem is dormant -- no box, no timer, no scan -- until there is
  /// actually audio to merge: this device finishes a call with a half
  /// ([onOwnCallAudioPosted]) or a `pangea.call_audio`/`_merged` event is synced
  /// ([handleSync]). The startup index scan `start()` therefore runs at that
  /// first signal rather than at bare login; a call from a previous session
  /// whose halves left the sync window is reconciled at the next call-audio
  /// activity, within the index TTL horizon the design already bounds
  /// convergence by.
  CallAudioMergeCoordinator? _mergeCoordinator;

  /// The live sync subscriptions that drive the coordinator's fast path -- a
  /// synced half schedules its call, a synced merge retires it, and a reconnect
  /// re-runs the durable index. Held so [dispose] can cancel them. CallService
  /// held no sync subscriptions before this feature.
  StreamSubscription<SyncUpdate>? _mergeSyncSubscription;
  StreamSubscription<SyncStatusUpdate>? _mergeSyncStatusSubscription;

  /// Tracks the sync-status machine so [handleSyncStatus] can spot a reconnect.
  final SyncReconnectDetector _syncReconnect = SyncReconnectDetector();

  /// Whether the coordinator's durable index storage loaded and the coordinator
  /// was started. Trigger forwarding gates on this, so a device (or a headless
  /// test) whose GetStorage backing is unavailable leaves the coordinator dark
  /// rather than driving an unloaded box into an unhandled async error. See
  /// [_activateMergeCoordinator].
  bool _mergeReady = false;

  /// Triggers received while the coordinator's storage is still loading, held so
  /// none is lost. [_activateMergeCoordinator] replays them in order once ready,
  /// or discards them if the storage proves unavailable. Bounded by the triggers
  /// that arrive during the brief activation probe (typically zero or one).
  final List<void Function(CallAudioMergeCoordinator)> _pendingMergeTriggers =
      [];

  /// Set once the one-shot storage probe has FAILED: activation runs at most
  /// once, so a failed probe is terminal. Trigger forwarding then short-circuits
  /// -- without this, later triggers would keep buffering onto a coordinator
  /// that never becomes ready, growing [_pendingMergeTriggers] without bound.
  bool _mergeActivationFailed = false;

  /// Latches when the pre-ready buffer first hits its [_maxPendingMergeTriggers]
  /// cap, so the cap-hit is WARNED exactly once rather than once per dropped
  /// trigger (a flood large enough to reach the cap would otherwise emit a log
  /// storm). The drop is a deliberate, documented fail-open -- but an unexpected
  /// one, so it is surfaced rather than swallowed silently. Buffering happens
  /// ONLY in the one pre-ready probe window ([_mergeReady] is set once and never
  /// reset; after it, triggers route directly and never buffer), so saturation
  /// cannot recur and this latch is never cleared.
  bool _mergeBufferSaturated = false;

  CallService(
    this.client, {
    PangeaVoipDelegate? delegate,
    CallTokenRepo? tokenRepo,
    RtcFocusDiscovery? focusDiscovery,
    Duration? joinWithin,
    Duration? leaveWithin,
    CallTimeouts? timeouts,
    CallTranscriptOutbox? transcriptOutbox,
    bool recordingTranscriptEnabled = false,
    CallHalfResumer? halfResumer,
    RelationsFetcher? relationsFetch,
  }) : delegate = delegate ?? PangeaVoipDelegate(),
       timeouts = timeouts ?? pangeaCallTimeouts(),
       _tokens = tokenRepo ?? CallTokenRepo(),
       _discovery = focusDiscovery ?? RtcFocusDiscovery(),
       _transcriptOutbox = transcriptOutbox,
       _recordingTranscriptEnabled = recordingTranscriptEnabled,
       _halfResumer = halfResumer,
       _relationsFetch = relationsFetch,
       _joinWithin = joinWithin ?? const Duration(seconds: 30),
       _leaveWithin = leaveWithin ?? const Duration(seconds: 3) {
    // Only the (cheap, timer-free) sync subscriptions are wired here; the box +
    // coordinator come up lazily on the first call-audio signal. The handlers
    // build the subsystem only when they actually see call-audio work, so a
    // CallService constructed by a ringing-only widget build never touches
    // storage. The reconnect detector is stepped on every status regardless.
    _mergeSyncSubscription = client.onSync.stream.listen(handleSync);
    _mergeSyncStatusSubscription = client.onSyncStatus.stream.listen(
      handleSyncStatus,
    );
  }

  /// Brings the merge subsystem up on first use, constructing the per-client box
  /// + coordinator (and kicking off [_activateMergeCoordinator]) the first time,
  /// and returns the coordinator. Always non-null; readiness is tracked
  /// separately in [_mergeReady] and gated by [_driveMergeCoordinator].
  CallAudioMergeCoordinator _ensureMergeCoordinator() {
    var coordinator = _mergeCoordinator;
    if (coordinator != null) return coordinator;
    final index = ExpiringStorageBox(
      'call_audio_merge_${client.clientName}',
      ttl: const Duration(days: 30),
      // A free wrapper label around the coordinator's own payload, deliberately
      // NOT the box's reserved 'timestamp' key and independent of the
      // coordinator's inner payload keys.
      payloadKey: 'entry',
    );
    _mergeIndex = index;
    coordinator = CallAudioMergeCoordinator(
      relationsFetch: relationsFetcherFor(client),
      download: callAudioDownloaderFor(client),
      // #Pangea
      encode: encodeCallAudioOpus,
      // Pangea#
      upload: uploadCallAudio,
      // Room-aware: one coordinator sends the merges of calls across many rooms,
      // so the target room travels with each send. A room the client no longer
      // knows yields null, exactly as the per-device sender's own null.
      send: (roomId, content, txnId) async => client
          .getRoomById(roomId)
          ?.sendEvent(
            content,
            type: CallAudioMergedContent.relType,
            txid: txnId,
          ),
      // Null when the room is unknown -- the decision core treats that as "not
      // yet known" (pending), never as "not a DM" (terminal).
      isDmRoom: (roomId) {
        final room = client.getRoomById(roomId);
        return room == null ? null : room.directChatMatrixID != null;
      },
      // The two people a merge may cover: this account and the direct
      // chat's other member. Fewer while the room is unknown, which the
      // decision reads as "not yet", never as a verdict.
      participants: (roomId) {
        final peer = client.getRoomById(roomId)?.directChatMatrixID;
        final me = client.userID;
        return {?me, ?peer};
      },
      index: index,
      myUserId: () => client.userID ?? '',
      myDeviceId: () => client.deviceID,
    );
    _mergeCoordinator = coordinator;
    unawaited(_activateMergeCoordinator());
    return coordinator;
  }

  /// The merge coordinator, brought up on first use, for tests of its wiring.
  @visibleForTesting
  CallAudioMergeCoordinator get mergeCoordinator => _ensureMergeCoordinator();

  /// Forwards one [trigger] to the merge coordinator, bringing the subsystem up
  /// on first use.
  ///
  /// While the coordinator's storage is still loading the trigger is BUFFERED
  /// and replayed by [_activateMergeCoordinator] once ready -- so a call-audio
  /// signal in the brief activation window is never dropped. That closes the
  /// race where both this device's own post-call kick and its re-synced half
  /// land pre-ready and the call would otherwise never be indexed (the durable
  /// index's TTL convergence only helps calls that made it INTO the index). If
  /// the storage proves unavailable the buffer is discarded and the subsystem
  /// stays dark. A no-op after disposal.
  /// A hard SIZE backstop on the pre-ready buffer. Two bounds guard it: the
  /// probe is TIME-limited (see [_activateMergeCoordinator]), so the buffer's
  /// LIFETIME is short; and this cap bounds its SIZE against a single
  /// synchronous [handleSync] (or a slow-probe window) delivering a pathological
  /// flood, which no event-loop turn interrupts. It sits FAR above any real
  /// sync's call-audio event count -- one call posts ~two halves, so this is
  /// ~2000 recent calls in one window -- so it never drops an ordinary valid
  /// trigger (the failure the low cap it replaced had); a call dropped only at
  /// this extreme reconciles when its half re-syncs.
  static const _maxPendingMergeTriggers = 4096;

  void _driveMergeCoordinator(
    void Function(CallAudioMergeCoordinator) trigger,
  ) {
    if (_disposed || _mergeActivationFailed) return;
    final coordinator = _ensureMergeCoordinator();
    if (_mergeReady) {
      trigger(coordinator);
    } else if (_pendingMergeTriggers.length < _maxPendingMergeTriggers) {
      _pendingMergeTriggers.add(trigger);
    } else if (!_mergeBufferSaturated) {
      // A pathological flood during the (time-limited) probe window: drop rather
      // than grow past the cap. A dropped call re-arrives (and is indexed) if its
      // half re-syncs; normal syncs never reach this. The drop is deliberate but
      // unexpected, so surface it ONCE per saturation episode -- warning per
      // dropped trigger would be a log storm at exactly the volume that trips it.
      _mergeBufferSaturated = true;
      Logs().w(
        'Call-audio merge trigger buffer saturated at '
        '$_maxPendingMergeTriggers during activation; further triggers this '
        'window are dropped and reconcile only if their half re-syncs',
      );
    }
  }

  /// The post-call kick: this device just posted its OWN `pangea.call_audio`
  /// half. Brings the merge subsystem up (lazily, on the first such call) and,
  /// once its storage is ready, indexes the call and evaluates whether this
  /// device should mix the two halves. A no-op after disposal; buffered while
  /// storage is loading, discarded if it is unavailable.
  void onOwnCallAudioPosted(
    String roomId,
    String callKey,
    String myUserId,
    String? myDeviceId,
  ) => _driveMergeCoordinator(
    (coordinator) =>
        coordinator.onCallFinished(roomId, callKey, myUserId, myDeviceId),
  );

  /// Starts the coordinator once its durable index storage is proven loadable,
  /// then replays anything buffered during the probe.
  ///
  /// The coordinator's startup scan and every trigger touch the
  /// [ExpiringStorageBox], which awaits GetStorage init; probing it here first
  /// means an environment where that storage is unavailable (a platform that
  /// denies it; a headless test with no path_provider) leaves the coordinator
  /// dark -- trigger forwarding stays gated, the buffer is discarded -- with one
  /// logged reason, instead of the scan's unawaited init throw (and every later
  /// trigger's) surfacing as an unhandled async error. In the app GetStorage is
  /// initialised at launch, so this resolves within a couple of event-loop turns
  /// and the coordinator starts as normal.
  ///
  /// KNOWN, ACCEPTABLE-V1: once started, [ExpiringStorageBox.read]/`write` do
  /// not await init (only `keys()`/`sweep()` do), but by then the probe has
  /// already awaited it, so a replayed or later trigger reads a loaded box.
  Future<void> _activateMergeCoordinator() async {
    final index = _mergeIndex;
    if (index == null) return;
    try {
      // Time-limited so a HUNG GetStorage init cannot keep the subsystem pending
      // -- and the trigger buffer growing -- for ever: a probe that does not
      // settle in this window throws TimeoutException, which the catch treats as
      // terminal (fail + clear) exactly like any other storage failure. A
      // healthy init resolves in a couple of event-loop turns, far inside it.
      await index.keys().timeout(const Duration(seconds: 15));
    } catch (e, s) {
      // Disposed while the probe was in flight: the service is gone, so do no
      // further work (no logging, no flag, no buffer touch) after teardown.
      if (_disposed) return;
      Logs().w(
        'Call-audio merge index storage unavailable; coordinator left idle',
        e,
        s,
      );
      // Storage is unavailable: the probe is terminal (it runs at most once), so
      // mark the subsystem failed and drop the buffered triggers rather than
      // replay them onto an unloaded box (which would throw unhandled on its
      // sweep). The failed flag stops later triggers re-buffering for ever.
      _mergeActivationFailed = true;
      _pendingMergeTriggers.clear();
      return;
    }
    if (_disposed) return;
    final coordinator = _mergeCoordinator;
    if (coordinator == null) return;
    _mergeReady = true;
    // Arms the periodic drain and runs the startup index scan.
    coordinator.start();
    // Replay everything buffered during the probe, in arrival order, now that
    // the box is loaded and forwarding is live.
    final pending = List<void Function(CallAudioMergeCoordinator)>.of(
      _pendingMergeTriggers,
    );
    _pendingMergeTriggers.clear();
    for (final trigger in pending) {
      try {
        trigger(coordinator);
      } catch (e, s) {
        // One buffered trigger throwing must not abort the replay and drop the
        // rest -- each is independent (a different call), so log and continue.
        Logs().w('A buffered call-audio merge trigger threw on replay', e, s);
      }
    }
  }

  /// Feeds one sync's joined-room timeline events to the merge coordinator: a
  /// `pangea.call_audio` half schedules an evaluation of its call, a
  /// `pangea.call_audio_merged` retires it. The routing itself lives in the
  /// top-level [dispatchSyncedCallAudioEvents] so it is unit-tested without a
  /// CallService, a Client or a coordinator. The subsystem is brought up lazily
  /// only when a call-audio event is actually present (the callbacks fire only
  /// then), and a still-loading coordinator buffers the event via
  /// [_driveMergeCoordinator] rather than dropping it.
  void handleSync(SyncUpdate update) {
    final userId = client.userID;
    if (userId != null) _lastUserId = userId;
    // A sync is the reliable "the network is up" signal, and the moment to
    // replay what did not land: a transcript half the app was killed before
    // publishing, a recording a slow connection parked. Launch and foreground
    // alone left a parked half waiting for ever on a page that simply stays
    // open (#3379). A no-op when the feature is off.
    _maybeFlushPendingTranscripts();
    dispatchSyncedCallAudioEvents(
      update,
      onHalf: (roomId, callKey) => _driveMergeCoordinator(
        (coordinator) => coordinator.onSyncedCallAudio(roomId, callKey),
      ),
      onMerged: (roomId, callKey) {
        _driveMergeCoordinator(
          (coordinator) => coordinator.onSyncedMergedEvent(roomId, callKey),
        );
        final room = client.getRoomById(roomId);
        if (room != null) fillPeerHalves?.call(room, callKey);
      },
    );
  }

  /// Fills in whatever a call's recordings can still give, when they all land.
  /// The run at call end gives up after seconds, and a recording a slow
  /// connection parked lands minutes later (#3379). Supplied by the widget
  /// layer, where the subscription and language controllers live.
  void Function(Room room, String callKey)? fillPeerHalves;

  void _maybeFlushPendingTranscripts() {
    if (!_recordingTranscriptEnabled) return;
    final now = DateTime.now();
    final last = _flushedPendingTranscriptsAt;
    if (last != null && now.difference(last) < flushEvery) return;
    _flushedPendingTranscriptsAt = now;
    unawaited(flushPendingCallTranscripts());
  }

  /// How often a sync may try again, so a phone on a bad connection is not
  /// re-reading the room for a parked half on every sync.
  @visibleForTesting
  Duration flushEvery = const Duration(minutes: 1);

  /// Replays this device's own transcript halves whose hangup-time publish did
  /// not land -- dropped when the app backgrounded or was killed at hangup,
  /// after the whole-recording speech-to-text returned but before the send
  /// confirmed. Called on the first sync after launch and on every foreground.
  ///
  /// Safe to call repeatedly and concurrently: each half is dropped the moment
  /// its resend confirms, and a half that already landed collapses server-side
  /// under its deterministic transaction id, so a resend is a no-op. A no-op
  /// entirely when the recording-based feature is off -- nothing is ever
  /// written to the outbox on the default path -- so this touches no storage
  /// then, exactly as before.
  Future<void> flushPendingCallTranscripts() async {
    if (!_recordingTranscriptEnabled) return;
    if (_disposed || _flushingTranscripts) return;
    _flushingTranscripts = true;
    try {
      // The resend needs the target room, and a cold launch reaches here before
      // the room list has finished loading out of the database. Waiting is
      // cheap and bounded (the load is local); without it getRoomById would
      // miss and the half would wait for the next foreground. Mirrors
      // [rejoinOffers], which waits for the same reason.
      try {
        await client.roomsLoading;
      } catch (e, s) {
        Logs().w('Could not wait for the room list before a flush', e, s);
      }
      if (_disposed) return;
      // Constructed here, not as a field default, so the default build makes
      // nothing until a replay actually runs (which only happens when the
      // feature is on). A test injects its own.
      final outbox = _transcriptOutbox ?? CallTranscriptOutbox();
      final owner = client.userID;
      if (owner != null) _lastUserId = owner;
      final fetch = _relationsFetch ?? relationsFetcherFor(client);
      await outbox.flush(
        (roomId, txnId, content) async => client
            .getRoomById(roomId)
            ?.sendEvent(
              content,
              type: CallTranscriptContent.relType,
              txid: txnId,
            ),
        // Only this account's own halves are replayed -- the store is shared by
        // every account on the device.
        owner: owner,
        // Read the room before every resend: a half that landed after its
        // process gave up on it is dropped, not sent again, and a room that
        // cannot be read keeps the record and sends nothing.
        inRoom: (roomId, content) async {
          final callKey = content['call_key'];
          if (owner == null || callKey is! String) return null;
          return ownCallHalfInRoom(
            fetch: fetch,
            roomId: roomId,
            callKey: callKey,
            relType: CallTranscriptContent.relType,
            senderId: owner,
            deviceId: content['device_id'] as String?,
          );
        },
      );
      if (_disposed) return;
      // Beside the transcript replay: the recordings a killed or parked finish
      // left on disk. Never credits -- crediting belongs to the hangup.
      final resumer = _halfResumer ??= CallHalfResumer(
        store: pendingCallAudioStoreForPlatform(),
        fetch: fetch,
        upload: uploadCallAudio,
        send: (roomId, type, content, txnId) async => client
            .getRoomById(roomId)
            ?.sendEvent(content, type: type, txid: txnId),
        outbox: outbox,
        onAudioPosted: onOwnCallAudioPosted,
      );
      await resumer.resume(owner: owner);
    } finally {
      _flushingTranscripts = false;
    }
  }

  /// A recording's upload on a fresh token. The homeserver reads the token once
  /// the whole body has arrived, and sync only refreshes one with a minute left,
  /// so an upload slower than that came back 401 after all those minutes.
  Future<Uri> uploadCallAudio(
    Uint8List bytes, {
    required String filename,
    required String contentType,
  }) async {
    await client.ensureNotSoftLoggedOut(slowUploadWindow);
    return client.uploadContent(
      bytes,
      filename: filename,
      contentType: contentType,
    );
  }

  static const slowUploadWindow = Duration(minutes: 4);

  /// Deletes every call recording this account left waiting on this device.
  /// Run when the account signs out: a recording is the learner's, and the
  /// next person to sign in here must not upload it under their name or find
  /// it on disk.
  Future<void> purgePendingCallAudio() async {
    final owner = client.userID ?? _lastUserId;
    if (owner == null) return;
    try {
      await (_halfResumer?.store ?? pendingCallAudioStoreForPlatform())
          .purgeOwner(owner);
    } catch (e, s) {
      Logs().w('Could not purge the pending call recordings', e, s);
    }
  }

  /// Re-runs the merge coordinator whenever the sync loop RECONNECTS -- an error
  /// that has since recovered to finished. The edge detection lives in
  /// [SyncReconnectDetector] so its exact semantics are unit-tested directly.
  ///
  /// The detector is stepped on EVERY status so its state machine keeps
  /// tracking a reconnect across the intermediate statuses. It never BRINGS UP
  /// the subsystem, though: a reconnect with no coordinator yet has no index to
  /// reconcile, so it forwards to an already-running coordinator only.
  void handleSyncStatus(SyncStatusUpdate update) {
    // No work after dispose, uniform with the other triggers (handleSync routes
    // through _driveMergeCoordinator, which checks _disposed): a disposed
    // service neither steps the detector nor re-runs a torn-down coordinator.
    if (_disposed) return;
    final reconnected = _syncReconnect.step(update.status);
    if (reconnected && _mergeReady) _mergeCoordinator?.onReconnected();
  }

  /// The focus this homeserver advertises, or null if it advertises none.
  ///
  /// Resolved by fetching `.well-known` rather than reading [Client.wellKnown]:
  /// this app configures its homeserver from its own environment and never calls
  /// `checkHomeserver`, so that field is never populated and reading it would
  /// report calling unavailable everywhere.
  ///
  /// Memoized including the negative answer — a homeserver with no focus is a
  /// deployment fact, not a transient one, and re-asking on every chat screen
  /// would be a request per room opened.
  Future<RtcFocus?> resolveFocus() => _resolving ??= () async {
    final homeserver = client.homeserver;
    if (homeserver == null) return null;
    try {
      return _focus = await _discovery.discover(homeserver);
    } catch (e, s) {
      // Only a definitive answer is remembered, so a blip does not hide the call
      // button for the session. But the chat header asks on every direct room
      // opened, so an outage would otherwise mean a request per room — the
      // failure is held briefly to keep a retry from becoming a flood.
      Logs().d('RTC focus lookup failed, will retry shortly: $e');
      // A lookup already in flight when the account logs out resumes here, so
      // the guard belongs at the point of scheduling, not only in dispose.
      if (_disposed) return null;
      // Until a retry answers, the call buttons are hidden. Once per session:
      // the retry repeats every [_retryFocusAfter] for as long as the lookup
      // keeps failing, and the first event carries the signal.
      unawaited(
        ErrorHandler.logErrorOnce(
          key: focusLookupFailedKey,
          e: e,
          s: s,
          data: const {},
        ),
      );
      _focusRetry?.cancel();
      _focusRetry = Timer(_retryFocusAfter, () => _resolving = null);
      return null;
    }
  }();

  /// The [ErrorHandler.logErrorOnce] key a failed focus lookup spends.
  static const focusLookupFailedKey = 'rtc_focus_lookup_failed';

  /// How long a failed lookup is left in place before the next ask retries it.
  static const _retryFocusAfter = Duration(seconds: 30);

  /// How long leaving waits for a join that has not landed. Past this the leave
  /// goes anyway: the membership expires by itself, and holding the microphone
  /// open is the worse outcome.
  static const _settleEnterWithin = Duration(seconds: 5);

  /// How long announcing this device's membership may take. Generous, because
  /// it is a state write plus its echo, and giving up costs the call.
  static const _announceWithin = Duration(seconds: 20);

  /// Drops a held failure so the next [resolveFocus] asks immediately.
  @visibleForTesting
  void retryFocusNow() => _resolving = null;

  /// The focus, once [resolveFocus] has answered. Null before that, and null on a
  /// homeserver that advertises none.
  RtcFocus? get focus => _focus;

  /// Constructed lazily and exactly once.
  ///
  /// Deliberately not built in the constructor: `VoIP()` is not inert. It scans every
  /// joined room for existing call memberships and can invoke
  /// `delegate.handleNewGroupCall` before returning, and it dereferences
  /// `delegate.mediaDevices` inline — so it must not run until the delegate is fully
  /// live, and should not run at all for an account that never places a call.
  ///
  /// [timeouts] is passed rather than left to the SDK's defaults. Those put a
  /// delayed-leave restart on the wire every four seconds per participant, and
  /// every device on the same period; see [CallDelayedLeave] for what replaces
  /// them and why the two numbers had to move together.
  VoIP get voip => _voip ??= VoIP(client, delegate, timeouts: timeouts);

  /// The delayed-leave timings this account's calls run with, drawn once.
  ///
  /// Held here rather than built inside [voip] so the draw is stable across the
  /// account's calls and so a test can read what was actually passed.
  final CallTimeouts timeouts;

  /// Joins (or starts) the call in [room], returning the grant needed to connect
  /// its media.
  ///
  /// The Matrix session is kept here rather than handed back. A caller does
  /// nothing with it but pass it to [announce] and [retract], and the SDK object
  /// cannot be stood up outside a live VoIP instance — so holding it here is both
  /// simpler for callers and what lets the calling flow be tested at all.
  Future<CallToken> join(Room room) async {
    // The SDK identifies our membership per VoIP instance, so a second join
    // would overwrite the first's identity and leave that call advertised with
    // nobody able to retract it. The claim is taken before the first await, so
    // there is no window for a second caller to pass the same check.
    // A call whose leave was given up on is not live — nothing has been able to
    // retract it — so it must never block a new one. This is what makes it safe
    // to KEEP that session rather than release it: releasing it was how a later
    // retry came to find nothing and report a success it had not achieved.
    if (_abandonedMembership && _current != null) {
      Logs().w('Discarding a call whose membership could not be retracted');
      _current = null;
      _abandonedMembership = false;
    }
    if (_current != null || _joining) {
      throw const AlreadyInACall();
    }
    _joining = true;
    _claimedRoomId = room.id;
    final attempt = ++_joinAttempt;
    // Before anything is fetched. A leave still in flight from the last call
    // holds this room's session, and starting over the top of it means the new
    // membership is published into a session that is about to be left.
    await settlePendingLeave();
    try {
      // Bounded, because this claim is what stands between the account and
      // every other call it could make or take. Three round-trips happen inside
      // it — focus discovery, the session, the token — and any of them can hang
      // on a bad network. Held for good, the claim suppressed every incoming
      // ring and refused every new call until the app was restarted, with no
      // way to release it: a hangup cannot give back a call that never arrived.
      return await _join(room, attempt).timeout(_joinWithin);
    } on TimeoutException {
      // Released here rather than left to the guard below, which by then would
      // see the bumped attempt and decline to touch a claim this call still
      // owns. Whatever is still in flight belongs to nobody now, so it must not
      // install itself as this account's call when it finally lands.
      _joining = false;
      _joinAttempt++;
      Logs().w('Gave up joining the call; it took too long to come up');
      rethrow;
    } finally {
      // Only if this attempt still owns the claim. A later join takes it over
      // when this one has been given up on, and clearing it then reported the
      // account free while that newer join was still in flight — so a third
      // call could start on top of it.
      if (attempt == _joinAttempt) _joining = false;
    }
  }

  /// How long one attempt to ring may take. Two attempts, so the caller waits
  /// at most twice this before the call gets on with ringing out.
  static const _ringWithin = Duration(seconds: 10);

  /// EVERY leave that was given up on and is still running. The next call in
  /// this room waits for all of them rather than racing any.
  ///
  /// A SET, not a slot, and the difference is the whole of what this holds. A
  /// slot records the LATEST leave, which silently UNRECORDS the one before it
  /// — and a leave dropped from the tracker is exactly as invisible to
  /// [settlePendingLeave] and to the wait in [announce] as one that was never
  /// funnelled through [_leave] at all. Two can be outstanding at once by the
  /// ordinary route: [retract] gives up waiting on its leave without stopping
  /// it, the redial that follows is abandoned mid-join, and the leave that
  /// abandonment issues for the session it was holding is a second one. On a
  /// slot the second finishes, clears it, and the first is left in flight with
  /// nothing waiting for it — so the call after that publishes its membership
  /// into the session both of them hold, and the first lands late and retracts
  /// a LIVE call's membership. That is the exact failure the funnel exists to
  /// prevent, moved one level down into what the funnel writes to.
  final Set<Future<void>> _leaving = {};

  /// Records a leave still in flight, and forgets it the moment it finishes —
  /// never before.
  ///
  /// The clearing is tied to the leave's OWN completion, not to any waiter
  /// giving up on it. A waiter that cleared it on timeout let the next call stop
  /// waiting for a leave still running, and — because the session is fetched by
  /// room, so a redial lands on the very object that leave still holds — the
  /// next call would then publish its membership straight into a session this
  /// leave is about to retract.
  void _setPendingLeave(Future<void> leaving) {
    _leaving.add(leaving);
    unawaited(
      leaving
          .whenComplete(() => _leaving.remove(leaving))
          .catchError((Object _, StackTrace _) {}),
    );
  }

  /// Every leave still outstanding, as one future to wait on, or null when
  /// there are none.
  ///
  /// A SNAPSHOT of the set, so a leave issued while somebody is already waiting
  /// does not extend that wait. Which is right for both kinds of leave that can
  /// appear inside one, and for opposite reasons: a leave belonging to a LATER
  /// call takes its own snapshot when its turn comes, while a leave belonging to
  /// the very call that is waiting — this call's own hangup — is not something
  /// to wait for at all, since waiting for it would be waiting for a session to
  /// be left in order to enter it.
  ///
  /// So a waiter cannot decide anything by re-reading this: a `Future<void>`
  /// does not say whose leave it is. [announce] asks the service's own state
  /// instead — see [announceStillHolds].
  ///
  /// A RETRACT IN FLIGHT COUNTS, EVEN WHEN IT IS HOLDING NO LEAVE AT THIS
  /// INSTANT. What a redial has to be ordered behind is every leave this
  /// service is STILL GOING TO ISSUE, not merely the ones already on the wire.
  /// [_leaving] holds a leave only while its future is outstanding, and it
  /// forgets one that FAILED just as readily as one that worked — so between
  /// the retract's retries, while it sleeps for a second and then two, there is
  /// a retract that will issue another leave and nothing in [_leaving] to see
  /// it by. In that window [settlePendingLeave] found nothing to wait for and
  /// [announce] skipped its whole guard, [announceStillHolds] included, because
  /// that guard is nested inside "is there a pending leave". The redial
  /// published its membership into the session — fetched by ROOM, so the very
  /// object the sleeping retract still holds — and the retract woke and took
  /// the LIVE call's membership straight back off it.
  Future<void>? get _pendingLeaves {
    final outstanding = <Future<void>>[..._leaving, ?_retracting];
    return outstanding.isEmpty ? null : Future.wait(outstanding);
  }

  /// Issues a leave and records it among the pending ones, in that order and
  /// with nothing awaited in between.
  ///
  /// EVERY LEAVE THIS SERVICE ISSUES MUST BE ONE THE NEXT JOIN CAN WAIT FOR.
  /// [settlePendingLeave] and the wait in [announce] are the whole machinery for
  /// ordering a redial behind a leave that has not finished, and both of them
  /// read [_leaving] — so a leave that was never recorded there is not merely
  /// unwaited-for, it is invisible to the thing built to serialise leaves. The
  /// session is fetched by ROOM, so the redial is handed the very object the
  /// unrecorded leave still holds: it sees nothing to wait for, publishes its
  /// membership into that session, and the older leave lands afterwards and
  /// takes the LIVE call's membership back. That is worse than the abandoned
  /// membership the leave was cleaning up, which expires by itself in minutes,
  /// where a conversation dropped mid-sentence does not come back.
  ///
  /// A funnel rather than a rule to remember at each site, because remembering
  /// is exactly what failed: [retract] recorded its leave and the abandoned-join
  /// path did not, and nothing at either site said which of the two it was. With
  /// one way to leave there is no second site to keep in step.
  Future<void> _leave(GroupCallSession session) {
    final leaving = session.leave();
    _setPendingLeave(leaving);
    return leaving;
  }

  /// Waits for every leave that was given up on to actually finish.
  ///
  /// Bounded: waiting longer would hold up a call the learner is asking for now,
  /// so after the window the call goes ahead. But the pending leaves are NOT let
  /// go of here — each clears itself when it completes — so every call that
  /// starts while any is still running waits for it in turn rather than racing
  /// it. That is the whole protection against a stale leave retracting a fresh
  /// call's membership; dropping it on the first timeout threw that protection
  /// away for every call after.
  @visibleForTesting
  Future<void> settlePendingLeave() async {
    final leaving = _pendingLeaves;
    if (leaving == null) return;
    Logs().i('Waiting for every leave still running to finish');
    try {
      await leaving.timeout(_leaveWithin);
    } catch (_) {
      // Waited as long as is reasonable; the leaves keep running and are
      // forgotten only when they finish, not here.
    }
  }

  /// Puts a still-running leave in place, for tests.
  @visibleForTesting
  void setPendingLeaveForTest(Future<void> leaving) =>
      _setPendingLeave(leaving);

  /// Whether any leave is still being waited for. For tests.
  @visibleForTesting
  bool get hasPendingLeaveForTest => _leaving.isNotEmpty;

  /// How many leaves are still outstanding. For tests: the count is what tells
  /// a tracker that KEEPS both from one that has quietly replaced the first.
  @visibleForTesting
  int get pendingLeaveCountForTest => _leaving.length;

  /// Numbers each ring this session sends, so two calls sharing a membership
  /// cannot share a transaction id.
  int _ringSeq = 0;

  String? _lastRingTxid;

  /// The transaction id of the ring just sent, for tests.
  @visibleForTesting
  String? get debugLastRingTxidForTest => _lastRingTxid;

  /// How long one attempt to take the membership back may take.
  final Duration _leaveWithin;

  /// How long the whole join may take before it is treated as failed. Injected
  /// so a test can prove the claim is released without waiting out the real one.
  final Duration _joinWithin;

  /// Gives up a join this account no longer wants.
  ///
  /// Hanging up while a call is still coming up used to leave the claim held
  /// until the network finally answered — up to the whole join timeout — and
  /// for that long every incoming ring was suppressed and every new call
  /// refused, with the screen already closed. Anything still in flight is
  /// disowned so it cannot install itself afterwards.
  void abandonJoin(int attempt) {
    // Only the attempt that made the claim may give it up. A call refused
    // because this account was already joining never held it, and cancelling on
    // its way out took down somebody else's join in flight.
    if (!_joining || attempt != _joinAttempt) return;
    _joinAttempt++;
    _joining = false;
    Logs().i('Gave up a join the user no longer wants');
  }

  /// Which join attempt is current. A caller keeps this so it can give up its
  /// OWN join later, and nobody else's.
  int get joinAttempt => _joinAttempt;

  /// Whether a join that was given up on should hand its session back.
  ///
  /// It must not, when anyone else could be using it. The session is fetched by
  /// ROOM — one direct message holds at most one call — so a later attempt in
  /// the same room is handed this very object, and leaving it would retract the
  /// call that is actually up. That is worse than the leak it was meant to
  /// prevent: a membership left behind expires by itself in minutes, while a
  /// live call cut off is a conversation dropped.
  ///
  /// [joinInFlight] covers the attempt that has not claimed the session yet:
  /// it will, and it will apply this same rule if it is abandoned in turn.
  @visibleForTesting
  static bool releasesAbandonedSession({
    required bool joinInFlight,
    required bool isCurrent,
  }) => !joinInFlight && !isCurrent;

  /// Which join is the live one. A join that was given up on keeps running —
  /// there is no cancelling a request in flight — so it is told apart by this
  /// rather than left to install itself over the top of whatever came after.
  int _joinAttempt = 0;

  /// Stops a join the account no longer wants, handing back anything it had
  /// already taken.
  ///
  /// AN AWAIT IS A PLACE A DECISION CAN BE SUPERSEDED, AND NOTHING AFTER ONE MAY
  /// ACT ON THE DECISION THAT PRECEDED IT. Coming up is three network
  /// round-trips, and both a hangup ([abandonJoin]) and a logout can land inside
  /// any of them — so what this account wanted when a step was issued says
  /// nothing about what it wants when that step answers. Called after EVERY
  /// await in [_join] rather than once at the end, because the end is not
  /// reached on the paths that matter: the check used to sit below the token
  /// request, so a token that threw carried the failure out past it and the
  /// session fetched a moment earlier was never handed back — a membership left
  /// advertised for the minutes it takes to expire.
  ///
  /// The same shape as `_decisionHolds` and `_step` in `ActiveCall`, and as the
  /// session gate in `CallCaptureService.start`.
  ///
  /// [session] is whatever this join is holding by the time it gets here, and
  /// null before it holds anything. Handed back on exactly the terms
  /// [releasesAbandonedSession] states, and BEFORE either throw below, so the
  /// release is not something a caller has to remember to do on the way out.
  Future<void> _stopIfSuperseded(
    int attempt, {
    GroupCallSession? session,
  }) async {
    if (!_disposed && attempt == _joinAttempt) return;
    // The account went away while this join was in flight, or the join itself
    // was given up on. Storing the session now would advertise a membership
    // that nothing is left to retract, and it would stand until it expired
    // minutes later.
    if (session != null &&
        releasesAbandonedSession(
          joinInFlight: _joining,
          isCurrent: identical(session, _current),
        )) {
      try {
        // Through [_leave], never straight at the session. This leave runs in
        // the one window where nothing else is holding the room — the join that
        // owned it has been given up on and the redial has not claimed it yet —
        // so it is precisely the leave a redial has to be able to wait for.
        await _leave(session);
      } catch (e, st) {
        Logs().w('Could not leave a call abandoned during teardown', e, st);
      }
    }
    // Disposal keeps saying so in its own words: it is the one of the two that
    // means the whole service is gone rather than this one call, and the
    // distinction is what a reader of the log needs.
    _stopIfDisposed();
    throw StateError('the call was abandoned while joining');
  }

  /// The two network steps of joining, named so the sequence and the checks
  /// between them can be observed. Neither can be stood up in a unit test — one
  /// needs a live SFU and the other the choreographer — and the ordering is the
  /// part worth testing.
  ///
  /// Room-scoped call id: one direct message room holds at most one live call,
  /// and both clients derive the same id without coordinating.
  @protected
  Future<GroupCallSession> fetchSession(
    Room room,
    RtcFocus focus,
  ) => voip.fetchOrCreateGroupCall(
    room.id,
    room,
    focus.backendForRoom(room.id),
    'm.call',
    'm.room',
    // Defaults to true, which pre-generates and broadcasts an E2EE key before the
    // call even starts. With e2eeEnabled false the SDK returns early from that work
    // anyway, so this changes no behaviour — it just stops us asking for key
    // distribution we have deliberately turned off.
    preShareKey: false,
  );

  @protected
  Future<CallToken> requestToken(Room room, RtcFocus focus) =>
      _tokens.requestToken(
        client: client,
        roomId: room.id,
        focusServiceUrl: focus.serviceUrl,
      );

  Future<CallToken> _join(Room room, int attempt) async {
    // A leave still finishing was waited for before this ran, and a hangup can
    // land inside that wait like any other.
    await _stopIfSuperseded(attempt);
    final f = await resolveFocus();
    // Before anything is constructed: discovery is a network round-trip, and
    // both the account and the user's mind can change inside it.
    await _stopIfSuperseded(attempt);
    if (f == null) {
      throw StateError('this homeserver advertises no MatrixRTC focus');
    }

    final session = await fetchSession(room, f);
    // BEFORE the token is asked for, not after. A join nobody wants any more
    // must not spend a choreographer request on itself, and — the reason this
    // moved — the session it is holding has to be handed back on a path that
    // does not depend on that request ever answering.
    await _stopIfSuperseded(attempt, session: session);

    final CallToken grant;
    try {
      grant = await requestToken(room, f);
    } catch (_) {
      // A token failure is the caller's to hear, but a join abandoned while it
      // was in flight still owns a session, and the throw would carry straight
      // past the check below and leave it advertised. Asked here so the release
      // happens on the failing path too; when nothing superseded this join the
      // guard returns and the original failure goes on out.
      await _stopIfSuperseded(attempt, session: session);
      rethrow;
    }
    await _stopIfSuperseded(attempt, session: session);

    _markCallBegun(session);
    return grant;
  }

  /// Every device of this account holding a live membership in the current call,
  /// this one included.
  ///
  /// The SDK adds another of your own devices as an ordinary participant — it
  /// excludes only the exact local device from mesh setup — so these come
  /// straight off the session.
  /// Read from room state rather than the session's participant list, because
  /// this has to answer before this device has announced itself — the whole
  /// point is to know whether to record from the first word, and the session
  /// does not list anyone until membership changes have been processed.
  ///
  /// Expired memberships are skipped: a device that crashed stops renewing, and
  /// treating it as present would hand it a recording it cannot make.
  List<String> get myDeviceIdsInCall {
    final session = _current;
    if (session == null) return const [];
    // Every state key, not the one this device's id resolves to. Where a room
    // keys membership per device, asking for "this user's key" returns only this
    // device — and every device would then believe it was alone and record.
    return [
      for (final memberships
          in session.room.getCallMembershipsFromRoom(voip).values)
        for (final m in memberships)
          if (m.userId == client.userID &&
              m.callId == session.groupCallId &&
              !m.isExpired)
            m.deviceId,
    ];
  }

  /// Whether anyone other than this account is still in the call.
  ///
  /// A direct-message call is over when the other person leaves; there is nobody
  /// left to talk to, and staying would hold a microphone open for a
  /// conversation that has ended.
  bool get hasRemoteParticipants {
    final session = _current;
    if (session == null) return false;
    return session.participants.any((p) => p.userId != client.userID);
  }

  /// Whether THIS device is already in a call, anywhere.
  ///
  /// The local session, not room state — so a stale membership a failed retract
  /// left behind does not read as busy and silence the next incoming call, and
  /// a call genuinely in progress does suppress a second ring.
  /// Includes the join in flight, not just [_current]: a call is claimed by
  /// [_joining] before the session exists, and a ring arriving in that window
  /// would show a prompt whose answer could only fail when the second join is
  /// refused.
  bool get isBusy => busyFrom(
    hasSession: _current != null,
    abandoned: _abandonedMembership,
    joining: _joining,
  );

  /// Whether this account is in a call, for the purpose of refusing new ones and
  /// suppressing rings.
  ///
  /// A session whose membership could not be taken back does NOT count. It is
  /// kept only so a later attempt has something to retry with — nothing is live,
  /// and the membership expires by itself. Counted, it went on suppressing every
  /// incoming ring, so the learner simply stopped receiving calls until they
  /// happened to place one themselves.
  @visibleForTesting
  static bool busyFrom({
    required bool hasSession,
    required bool abandoned,
    required bool joining,
  }) => (hasSession && !abandoned) || joining;

  /// Fires when participants join or leave the current call.
  Stream<MatrixRTCCallEvent>? get callEvents =>
      _current?.matrixRTCEventStream.stream;

  /// Rings the other side, and returns the notification's event id.
  ///
  /// A timeline event rather than relying on membership: membership is room
  /// state, and state changes do not fire push rules, so a learner whose app was
  /// closed would never learn they were called. This is what push delivers.
  ///
  /// Referenced to our own membership event, per MSC4075 — that is how a
  /// receiver knows which call it is, and it is what a decline points back at.
  /// Null if our membership is not yet in room state, in which case the call
  /// still works, it just does not ring: better silent than crashing.
  Future<String?> ring(
    Room room, {
    required String membershipEventId,
    required bool video,
  }) => _ring(room, membershipEventId: membershipEventId, video: video);

  /// [ring] for a call played for an activity session: the same ring, tagged
  /// with [activityRoomId] (activities-by-call contract, section 2). Its own
  /// method so [ring]'s signature, which test doubles override, is unchanged.
  Future<String?> ringForActivity(
    Room room, {
    required String membershipEventId,
    required bool video,
    required String activityRoomId,
  }) => _ring(
    room,
    membershipEventId: membershipEventId,
    video: video,
    activityRoomId: activityRoomId,
  );

  Future<String?> _ring(
    Room room, {
    required String membershipEventId,
    required bool video,
    String? activityRoomId,
  }) async {
    // One transaction id across both attempts, and a different one for every
    // call. A send whose response is lost may already have reached the server,
    // and the ring's id is what a decline points back at — without it the caller
    // sits through the whole ring and records the call as unanswered when it was
    // turned down. Reusing the id makes the server hand back the event the first
    // attempt created.
    //
    // The membership alone is not enough to name a call. A retract that failed
    // leaves the membership in place and the next call in that room reuses it,
    // so the two calls would ring with the SAME transaction id: the server hands
    // back the FIRST call's ring, and a decline of that one — long since sent —
    // marks the new call as turned down. A decline landing on the wrong call has
    // been paid for twice already.
    //
    // The counter is NOT enough on its own. It lives on this service, so a page
    // reload or an app restart begins again at one -- and the membership event
    // id is reused whenever a join finds a membership already standing. The two
    // together then rebuild a transaction id this account has ALREADY used, the
    // homeserver recognises it, hands back the original ring and writes nothing.
    // The callee's phone never rings, while the caller sits through the full
    // lifetime and records a missed call. Measured on a live server: every ring
    // id was being sent exactly twice, the second creating no event at all.
    //
    // The moment of sending is what makes it unrepeatable, and it is taken once
    // here rather than per attempt, so the retry below still asks for the same
    // event rather than ringing twice.
    final txid = _lastRingTxid =
        'pangea.call.ring.$membershipEventId.${++_ringSeq}'
        '.${DateTime.now().microsecondsSinceEpoch}';
    final content = CallNotification(
      membershipEventId: membershipEventId,
      senderDeviceId: client.deviceID!,
      video: video,
      activityRoomId: activityRoomId,
    ).toContent(DateTime.now());

    // If both attempts lose their response while the event itself lands, the
    // caller never learns its id and a decline cannot be matched to it: the call
    // rings out and is recorded as unanswered rather than turned down. That is
    // accepted. The alternative — treating any decline in the room as this
    // call's — was tried and ended calls that had only just started, twice.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        // Bounded, like every other network step in a call's life. Coming up
        // waits for this before it starts the clock on somebody answering, and
        // the record waits for coming up — so a send that never came back left
        // the call ringing for ever and never wrote it down. A send that times
        // out may still have landed, which is what the stable transaction id
        // above is for: the retry gets the same event back rather than ringing
        // twice.
        return await room
            .sendEvent(
              content,
              type: PangeaEventTypes.callNotification,
              txid: txid,
            )
            .timeout(_ringWithin);
      } catch (e, s) {
        Logs().w(
          'Could not ring the other side (attempt ${attempt + 1})',
          e,
          s,
        );
      }
    }
    return null;
  }

  /// The membership event id that IDENTIFIES the call [attempt] began, or null.
  ///
  /// Read at the end of a call by a device that never held it: a device that
  /// joined a call already under way has no ring of its own to point at and
  /// nothing else to anchor its analytics to.
  ///
  /// A CALL'S ANCHOR MUST BE A MEMBERSHIP THAT CALL ITSELF PUBLISHED. Every
  /// writer keys on it — the transcript's transaction id is built from it, and
  /// so is the card — and both of those jobs assume it is unique per call. It
  /// is unique only because each publish takes a fresh event id; two calls that
  /// derive the SAME one are two calls of which only the FIRST is ever written,
  /// because a homeserver collapses a repeated transaction id from one device
  /// and hands back the earlier event. Nothing fails: the later call's whole
  /// transcript is absorbed as a duplicate of a call that had already ended,
  /// and its card is drawn with that call's duration.
  ///
  /// ADDRESSED TO A CALL, NOT TO A ROOM. [attempt] is the [joinAttempt] the
  /// caller's [ActiveCall] captured when it joined, and this answers only while
  /// that attempt still owns the live call. Keying by room instead was the
  /// collision reached through the READ: a call that is ending, and has not yet
  /// captured its own anchor, retries this at teardown; if a REDIAL has taken
  /// its place in the same room by then, a room-keyed read hands the ending
  /// call the redial's id, and two calls key their transcript and card on one
  /// membership. A stale attempt gets null and keeps whatever it already held.
  ///
  /// ROOM STATE IS NOT ASKED, AND CANNOT BE — see [_publishedMembershipEventId],
  /// which is what this reads instead.
  ///
  /// SETTLED BY [announce], NEVER LATER. The id arrives with the write's own
  /// response, so there is no echo to wait for and nothing for a second look
  /// to find: once announcing has returned, a call that has no anchor is a
  /// call that published no membership, and asking again cannot change that.
  String? membershipEventIdIn(int? attempt) {
    if (_disposed || _voip == null) return null;
    // Nothing to anchor once the live call is gone.
    if (_current == null) return null;
    // The identity gate, shared with every other anchor read: only the attempt
    // that owns the current call gets its id. The room is not asked, because the
    // room cannot tell a call from the redial that replaced it in it — which is
    // the whole of the bug this closes.
    return _anchorFor(attempt);
  }

  /// Every membership of ours the room is holding for the call in hand.
  ///
  /// Expiry is the only thing state itself can rule out, and it rules out very
  /// little: a membership stands for minutes after the call it belonged to has
  /// ended.
  List<CallMembership> _myMembershipsIn(Room room) {
    // An account with no user or device id of its own holds no memberships,
    // which is the honest answer rather than a crash. The bangs this replaces
    // were never load-bearing: nothing about a logged-out client makes it own
    // a membership, so there is no case where throwing said more than this.
    final userId = client.userID;
    final deviceId = client.deviceID;
    if (userId == null || deviceId == null) return const [];
    return [
      for (final m in room.getCallMembershipsForUser(userId, deviceId, voip))
        if (m.callId == _current?.groupCallId && !m.isExpired) m,
    ];
  }

  /// Any membership of ours still standing, a leftover of an earlier call
  /// included.
  ///
  /// The question a RETRACT asks on its way out — is there anything of ours
  /// left in this room to take back? — where a leftover counts like any other,
  /// which is why this one is deliberately not filtered.
  String? _myMembershipEventId(Room room) {
    final mine = _myMembershipsIn(room);
    return mine.isEmpty ? null : mine.first.eventId;
  }

  /// The membership event id the server gave THIS call's own publish. Null
  /// until this call has published one, which is the honest answer then: it
  /// has no identity yet.
  ///
  /// THE ROOM CANNOT BE ASKED WHICH CALL A MEMBERSHIP BELONGS TO, so it is not
  /// asked. The group call id IS the room id (one direct message holds at most
  /// one call, and both clients derive the same id without coordinating), so
  /// every membership of ours in this room matches the current call. There is
  /// ONE membership state event per account and device, so every write replaces
  /// the last, and local state learns of a write only when its echo comes back
  /// down /sync — which is after the previous call's write may also have
  /// arrived, under an id this call has never seen.
  ///
  /// NOTHING THE MEMBERSHIP CARRIES BREAKS THAT TIE. `call_id` is the room,
  /// `application`, `scope`, `foci_active` and `device_id` never move,
  /// `membershipID` is `VoIP.currentSessionId` and is minted once per VoIP
  /// instance rather than per call, and `feeds` is not emitted on this backend.
  /// Only `expires_ts` differs between two writes, and it is the device wall
  /// clock, which is not monotonic: a backward step between the previous call's
  /// write and this one leaves the older membership stamped LATER. Two proxies
  /// were built on state — a snapshot of what stood when the call began, then a
  /// floor on `expires_ts` — and each was defeated by its own sequence.
  ///
  /// SO THE WITNESS COMES FROM THE WRITE ITSELF. `GroupCallSession.enter()`
  /// returns the event id the server assigned to the membership THAT join
  /// published, and that id is a fact about one write which no later arrival,
  /// no clock and no state can disguise. It is captured in [announce] at the
  /// moment the call publishes and held here; state is never consulted.
  ///
  /// DELIBERATELY A CAPTURED RETURN VALUE, NOT A READ OF "THE CURRENT ONE".
  /// The two-minute refresh republishes the membership and the server mints a
  /// fresh event for it, so anything that asked the SDK for its current id
  /// would get a different answer either side of a refresh — two keys for one
  /// call. What is held here is what the join was handed, and it does not move
  /// for the life of the call.
  ///
  /// Synapse deduplicates a state write whose content matches the state it
  /// would replace, returning the EXISTING event id rather than minting a new
  /// one. Two calls whose enters both come back with that one id would share an
  /// anchor. THIS CALL DOES NOT DEFEND AGAINST IT, and the reason is that the
  /// coincidence it needs is unreachable, not merely unlikely:
  ///
  ///  - Every field but `expires_ts` is already identical across two calls in
  ///    one process (established above: the room-derived call id, the constant
  ///    application/scope/device id, `membershipID` fixed per VoIP instance,
  ///    `feeds` unemitted). So the ONLY thing that has to collide is
  ///    `expires_ts`, and it is `DateTime.now() + expireTsBumpDuration` off the
  ///    DEVICE clock. For the redial's stamp to equal the first call's to the
  ///    millisecond, the wall clock has to step BACKWARD by exactly the elapsed
  ///    time and land on that one millisecond — across a hang-up, a token
  ///    request and media initialisation, which are seconds of real work.
  ///  - AND the first call's ENTER event must still be the current membership
  ///    state for the dedup to match it: its retraction never landed, and it
  ///    never lived the two minutes to its first refresh (which rewrites
  ///    `expires_ts` and so mints a fresh id, breaking the match).
  ///
  /// A defence would have to compare the redial's id against the previous
  /// call's — retaining the previous call's key, the stored claim about the
  /// past this whole design exists to remove; the SDK author and an earlier
  /// review reached the same conclusion. If it were ever reached, the fix
  /// belongs in the write — something per-call in the content, so Synapse never
  /// dedups two calls onto one event — not a second check here.
  ///
  /// The same rule [peerPresenceInCurrentCall] applies to the PEER's
  /// memberships ("state older than this call cannot speak for it"), applied at
  /// last to our own — where it matters more, because our own membership is
  /// not merely read, it is PUBLISHED as the call's identity.
  ///
  /// A rejoin is not an exception. It announces itself afresh rather than
  /// reusing the standing membership — that is what re-enters the RTC session
  /// and renews the delayed leave — and the identity of the call it returned
  /// to is carried separately, as `ActiveCall._rejoinAnchorId`.
  String? _publishedMembershipEventId;

  /// The shared-slot anchor, but only to the call that owns it.
  ///
  /// THE ONE READ of [_publishedMembershipEventId] that hands it out, and it is
  /// no longer the source of truth: [announce] returns each call the id its OWN
  /// enter published, held per-call on the [ActiveCall]. This slot is only a
  /// mirror of the CURRENT call's id, read by [membershipEventIdIn] for a device
  /// asking after an anchor it never captured, and by the re-entrant guard in
  /// [announce]. It is owner-gated so it can never hand one call's id to
  /// another: a value comes back only while [owner] still owns the live call,
  /// null the instant a redial has taken it over.
  String? _anchorFor(int? owner) => owner != null && owner == _anchorOwner
      ? _publishedMembershipEventId
      : null;

  /// The join attempt that owns the current call's anchor.
  ///
  /// ONE identity for the whole anchor, and it is the [joinAttempt] the owning
  /// [ActiveCall] already holds. Every anchor path is addressed to a specific
  /// call by comparing against this: the write in [_anchorOn], the read in
  /// [membershipEventIdIn], and the entering-future scope in [announce]. There
  /// is no second notion of call identity stacked beside it to drift.
  ///
  /// THE RULE THIS ENFORCES: a call reads, publishes, and awaits only its OWN
  /// anchor. Neither a stale [ActiveCall] reading at teardown, nor a slow enter
  /// landing late, nor a redial that reused the same room or the same SDK
  /// session may be answered with — or hand over — a different call's identity.
  ///
  /// Set at [_markCallBegun], the instant a call becomes current, from
  /// [_joinAttempt] (which [join] has already bumped for this call). An
  /// `enter()` OUTLIVES the call that issued it — [retract] waits only
  /// [_settleEnterWithin] and then leaves — so a slow enter, and a stale reader,
  /// can both outlast the call; comparing their captured owner against this is
  /// what refuses them.
  ///
  /// The attempt, not the session object: sessions are fetched BY ROOM and a
  /// leave that failed part-way leaves the SDK's session in the registry for
  /// the next join to reuse — so two calls can be the SAME object, and identity
  /// by session would call them one.
  int? _anchorOwner;

  /// Takes the id [enter] published as this call's anchor, if [owner] still owns
  /// the current call.
  /// Mirrors the current call's published id into the owner-gated service slot
  /// that [membershipEventIdIn] reads. The value a call keys on is what
  /// [announce] returns to it, not this slot — so a superseded call does not
  /// lose its own id here; the refusal below only keeps the SHARED slot from
  /// being clobbered by a call that is no longer current.
  /// Every membership event id a call in this process has claimed as its anchor,
  /// mapped to the join attempt that claimed it. A WRITE-TIME SAFETY ASSERTION,
  /// not an anchor source: it never decides which id a call uses, it only
  /// refuses to let a SECOND call key on an id a DIFFERENT call already claimed.
  ///
  /// Keyed by call identity so a call's own resend collapses: the same owner
  /// re-registering the same id is a no-op, and only a different owner colliding
  /// on it throws. Bounded — a redial can only dedup onto a RECENT still-current
  /// membership, so the last [_maxClaimedAnchors] are more than enough, and the
  /// oldest are evicted rather than retained for the life of the process. It is
  /// NOT the previous call's key kept to RESOLVE an anchor (that stale past-state
  /// is what this design removed); it is a collision alarm and nothing else.
  final Map<String, int> _claimedAnchors = {};
  static const _maxClaimedAnchors = 64;

  /// Mirrors the current call's published id into the owner-gated service slot
  /// that [membershipEventIdIn] reads, and asserts no two calls share an id.
  /// The value a call keys on is what [announce] returns to it, not this slot —
  /// so a superseded call does not lose its own id here; the owner check below
  /// only keeps the SHARED slot from being clobbered by a call no longer current.
  void _anchorOn(int? owner, String? published) {
    if (published == null) {
      // A STATED FAILURE, NOT A GUESS. enter() returns null when it wrote no
      // membership at all — a leave already in flight on the session suppresses
      // the write. [announce] turns this into a loud failure; the log names it.
      Logs().w('The join published no membership; this call has no anchor');
      return;
    }
    if (owner != null) {
      // FINDING 3 / Synapse identical-content dedup, made loud. If two calls'
      // enters ever come back with the same event id — the astronomically rare
      // case argued unreachable at [_anchorOwner] — refuse to key the second on
      // it rather than silently overwriting the first's card and transcript. A
      // RESEND collapses: the same call (same owner) re-claiming its own id is a
      // no-op, so this never fires on a legitimate republish, only on a genuine
      // cross-call collision.
      final claimant = _claimedAnchors[published];
      if (claimant != null && claimant != owner) {
        Logs().e(
          'Membership $published is already the anchor of call $claimant; '
          'refusing to key call $owner on it (a dedup collision)',
        );
        throw StateError(
          'membership event id $published is already in use by another call',
        );
      }
      _claimedAnchors[published] = owner;
      while (_claimedAnchors.length > _maxClaimedAnchors) {
        _claimedAnchors.remove(_claimedAnchors.keys.first);
      }
    }
    if (owner != _anchorOwner) {
      // A redial superseded this call while its enter was in flight. Its id is
      // still ITS OWN — [announce] returns it to that call directly — but it is
      // no longer the CURRENT call, so it must not overwrite the shared slot the
      // current call now owns.
      Logs().d('A superseded enter landed; leaving the current call anchor');
      return;
    }
    _publishedMembershipEventId = published;
  }

  /// A call becomes the current one. It has published nothing yet, so it has
  /// no membership of its own and no anchor to answer with — and it takes a
  /// fresh owner, so nothing the last call is still waiting on, and no stale
  /// reader still holding the last call's attempt, may answer for it.
  void _markCallBegun(GroupCallSession session) {
    _current = session;
    _publishedMembershipEventId = null;
    _anchorOwner = _joinAttempt;
  }

  /// Calls arriving for this account, decided from the notification event.
  ///
  /// Replaces ringing off membership discovery: a notification is a timeline
  /// event, so it arrives the same way whether the app was open or woken by a
  /// push, and it carries how long to ring and which call it is.
  Stream<IncomingCallNotification> get incomingRings => client
      .onTimelineEvent
      .stream
      .where(
        (event) =>
            event.type == PangeaEventTypes.callNotification &&
            couldRingHere(event.room),
      )
      .map(
        (event) => IncomingCallNotification(
          event: event,
          myUserId: client.userID ?? '',
          // Busy is read from the local session, so this device's own stale
          // membership never suppresses a real incoming call, while a call
          // genuinely in progress does.
          alreadyJoined: isBusy,
        ),
      )
      .where(_worthRinging);

  /// Whether a notification should raise a prompt, saying so out loud when it
  /// should not.
  ///
  /// A ring dropped here leaves NO trace otherwise: the caller still rings out
  /// and still writes a missed-call card, so the room shows a call that the
  /// callee's screen never mentioned. That is indistinguishable, from the
  /// outside, from the notification never arriving -- which is what made this
  /// class of bug so hard to place.
  bool _worthRinging(IncomingCallNotification ring) {
    final now = DateTime.now();
    if (ring.shouldRing(now)) return true;
    // ONLY the busy case. Everything else a ring can fail on — expired, not a
    // ring, our own, naming no call — is ordinary traffic and says nothing
    // surprising. Being busy is the one where a real call reached this device
    // and was dropped anyway, leaving the caller to write a missed-call card
    // for a prompt that never appeared.
    //
    // Nothing here may throw: this runs inside a stream predicate, where an
    // error would take the ring stream down and stop the account receiving
    // calls at all. Only fields already parsed by shouldRing are read.
    try {
      // Busy must be the SOLE reason. Every other predicate of shouldRing is
      // required to pass here, or an expired or nameless ring that happens to
      // arrive while busy would be reported as suppressed by busy, and send the
      // next person reading this log after the wrong thing.
      final onlyBusy =
          ring.alreadyJoined &&
          // Not for the room we are already calling: that ring is the other
          // half of a simultaneous call, and the glare tie-break decides it.
          ring.event.room.id != _claimedRoomId &&
          ring.isCall &&
          ring.isRing &&
          ring.event.senderId != client.userID &&
          ring.membershipEventId != null &&
          !ring.hasExpiredBy(now);
      if (onlyBusy) {
        Logs().i(
          'Not ringing for ${ring.event.eventId} in ${ring.event.room.id}: '
          'this account reads as being in a call',
        );
        // And TELL them. Suppressing the ring in silence left the caller
        // listening to nothing until the ring timed out, and then wrote it
        // in their history as a call nobody answered -- when the truth is
        // that the line was busy. The decline goes back at once, carrying
        // the reason, so their screen can say so and stop.
        unawaited(
          decline(
            ring.event.room,
            notificationEventId: ring.event.eventId,
            reason: declineBusy,
          ),
        );
      }
    } catch (_) {
      // A diagnostic is never worth a dropped call.
    }
    return false;
  }

  /// Turns down the call [notification] announced, telling its caller.
  ///
  /// Points back at the notification event, per MSC4310, so the caller matches
  /// the decline to the exact call they rang rather than to the room.
  /// The reason a decline carries, when there is one worth carrying.
  ///
  /// A person saying no and a device that CANNOT take the call are different
  /// facts, and the caller deserves the difference: one is "they turned you
  /// down", the other is "they are on another call". Absent on an ordinary
  /// decline, so older clients and older events read exactly as before.
  static const declineReasonField = 'reason';
  static const declineBusy = 'busy';

  /// What a decline says, for every sender of one: the app, and the
  /// closed-app ring watcher, which has no room to send it through.
  static Map<String, Object?> declineContent(
    String notificationEventId, {
    String? reason,
  }) => {
    'msgtype': PangeaEventTypes.callDecline,
    'body': '',
    declineReasonField: ?reason,
    'm.relates_to': {
      'rel_type': 'm.reference',
      'event_id': notificationEventId,
    },
  };

  Future<void> decline(
    Room room, {
    required String notificationEventId,
    String? reason,
  }) async {
    try {
      await room.sendEvent(
        declineContent(notificationEventId, reason: reason),
        type: PangeaEventTypes.callDecline,
      );
    } catch (e, s) {
      Logs().w('Could not tell the caller the call was declined', e, s);
    }
  }

  /// Ring notifications sent by someone else in [room].
  ///
  /// Used to notice that the other person is calling us at the same moment we
  /// are calling them, which decides which side writes the call to the room.
  Stream<Event> ringsIn(Room room) => client.onTimelineEvent.stream.where(
    (event) =>
        event.room.id == room.id &&
        event.type == PangeaEventTypes.callNotification &&
        event.senderId != client.userID,
  );

  /// Every decline sent by someone else in [room].
  ///
  /// Deliberately not filtered to one call: a caller has to be listening before
  /// its own ring has finished sending, which is before it knows the id a
  /// decline would point at. Matching is the caller's job.
  Stream<Event> declinesIn(Room room) => client.onTimelineEvent.stream.where(
    (event) =>
        event.room.id == room.id &&
        event.type == PangeaEventTypes.callDecline &&
        event.senderId != client.userID,
  );

  /// Declines this account sent, from any of its devices.
  ///
  /// The mirror of [declinesIn], which deliberately leaves them out: a caller
  /// must never be hung up by its own decline. A device that is still ringing is
  /// the opposite case — somebody has turned this call down on another phone,
  /// and this one should stop offering to answer it.
  ///
  /// A decline is the only signal used for this. Answering elsewhere writes a
  /// membership, and reading THAT would silence real calls: a device that
  /// crashed leaves one behind that reads as live for about twelve minutes,
  /// which is why this feature does not use membership for liveness anywhere.
  /// The cost is a prompt that lingers on a second device until the ring lapses;
  /// it cannot end the answered call, because a caller ignores a decline once
  /// somebody is on the line.
  Stream<Event> ownDeclines() => client.onTimelineEvent.stream.where(
    (event) =>
        event.type == PangeaEventTypes.callDecline &&
        event.senderId == client.userID,
  );

  /// Whether [callerId] still claims a place in a call in [room].
  ///
  /// A caller who gives up before anybody answers sends nothing to say so —
  /// retracting the membership is the whole of it — so the absence of that
  /// membership is what tells a ringing device to stop offering a call nobody
  /// is on the other end of.
  ///
  /// Read as room STATE, never accumulated from events, and only for PRESENCE.
  /// Expiry is deliberately not read: a caller whose device died leaves a
  /// membership that reads live for minutes, and the ring's own lifetime is
  /// what bounds that case. Reading expiry here would restate SDK rules for no
  /// gain and drift from them.
  ///
  /// Matched on the state event's SENDER rather than its state key, because the
  /// key has three shapes across MSC3757 and per-device variants and only the
  /// sender is the same in all of them.
  ///
  /// Answered against the DEVICE that placed the ring when the ring says which
  /// one, because "does this user hold a membership anywhere in this room" is
  /// not the question. A caller with a second device that CRASHED in an
  /// earlier call leaves a non-empty membership standing for minutes, and it
  /// kept the prompt ringing after the calling device had retracted -- so the
  /// callee could answer a call that had already been cancelled. Falls back to
  /// the user-wide read when the ring names no device, which is the behaviour
  /// this had before.
  bool callerStillInCall(Room room, String callerId, {String? deviceId}) =>
      callerPresence(room, callerId, deviceId: deviceId) == PeerPresence.live;

  /// The same question with the third answer kept.
  ///
  /// The boolean above is right where a MISSING caller should simply leave
  /// things as they are -- the ring watcher only acts on a transition it has
  /// seen. Anywhere a decision turns on the caller NOT being there, use this:
  /// room state lags a join by seconds, and "their state has not arrived yet"
  /// is not "they are not calling".
  PeerPresence callerPresence(Room room, String callerId, {String? deviceId}) =>
      presenceIn(
        room.states[EventTypes.GroupCallMember]?.values ?? const [],
        callerId,
        deviceId: deviceId,
      );

  /// [callerPresence], read from member state however it was fetched. The
  /// closed-app ring watcher has no room to read, only the server's answer,
  /// and it has to reach the same verdict the banner does.
  static PeerPresence presenceIn(
    Iterable<StrippedStateEvent> memberStates,
    String callerId, {
    String? deviceId,
  }) {
    var sawTheirs = false;
    for (final state in memberStates) {
      if (state.type != EventTypes.GroupCallMember) continue;
      if (state.senderId != callerId) continue;
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      // An EMPTY list carries no device id -- there is no membership left to
      // hold one -- so it is attributed by its STATE KEY. A key naming a
      // device speaks for that device alone: the caller's laptop retracting
      // when it ended an earlier call says nothing about the phone that is
      // ringing now, and reading it as "that phone is gone" dropped the
      // recovered ring and rang the caller out. Only the legacy key that is
      // the bare user id, which no device can be read out of, speaks for the
      // whole user.
      final speaksForEveryDevice =
          memberships.isEmpty && state.stateKey == callerId;
      if (!speaksForEveryDevice &&
          deviceId != null &&
          !_belongsToDevice(state, memberships, deviceId)) {
        continue;
      }
      sawTheirs = true;
      if (memberships.isNotEmpty) return PeerPresence.live;
    }
    // They wrote state and it holds nothing: they have gone. Nothing of
    // theirs at all: we simply cannot see yet.
    return sawTheirs ? PeerPresence.gone : PeerPresence.unknown;
  }

  /// Whether the call [ring] was sent from is still standing, for deciding
  /// whether it is glare.
  ///
  /// Narrower than [callerPresence], which asks whether the device that rang
  /// holds ANY membership. Glare asks about one membership: the one the ring
  /// names. Only that membership standing says the ring is live, and only
  /// what that device wrote AFTER the ring can say it is over -- a
  /// retraction, or a fresh membership because they are now answering a call
  /// of ours. Anything it wrote before the ring predates the membership the
  /// ring was sent for, so it says nothing about that ring: a retraction left
  /// from an earlier call read as "gone" and had genuine simultaneous calling
  /// written twice, and a membership left from one read as "live".
  /// Everything else -- including state this device simply has not synced --
  /// is [PeerPresence.unknown] (pangeachat/.github#410).
  ///
  /// Ordered by the server's stamps on both sides, one clock.
  PeerPresence ringCallPresence(Room room, IncomingCallNotification ring) {
    // A ring that names no membership has nothing narrower to ask about; the
    // device's own standing is the answer.
    if (ring.membershipEventId == null) {
      return callerPresence(
        room,
        ring.event.senderId,
        deviceId: ring.senderDeviceId,
      );
    }
    final memberStates = room.states[EventTypes.GroupCallMember];
    if (memberStates == null || memberStates.isEmpty) {
      return PeerPresence.unknown;
    }
    var superseded = false;
    for (final state in memberStates.values) {
      switch (ringEvidenceIn(state, ring)) {
        case PeerPresence.live:
          return PeerPresence.live;
        case PeerPresence.gone:
          superseded = true;
        case PeerPresence.unknown:
          break;
      }
    }
    return superseded ? PeerPresence.gone : PeerPresence.unknown;
  }

  /// What ONE member state event says about the call [ring] was sent from,
  /// by the rules of [ringCallPresence].
  ///
  /// Its own question because evidence that arrives AFTER a ring has to be
  /// judged one event at a time, in the order it arrived. Room state keeps
  /// only the newest event per key, so a sync that carries their membership
  /// and then their retraction leaves only the retraction to re-read -- and a
  /// genuine simultaneous call read back from that collapsed state looked
  /// like a call that had already ended.
  PeerPresence ringEvidenceIn(
    StrippedStateEvent state,
    IncomingCallNotification ring,
  ) {
    final callerId = ring.event.senderId;
    final deviceId = ring.senderDeviceId;
    final named = ring.membershipEventId;
    if (state.type != EventTypes.GroupCallMember) return PeerPresence.unknown;
    if (state.senderId != callerId) return PeerPresence.unknown;
    final memberships = state.content['memberships'];
    if (memberships is! List) return PeerPresence.unknown;
    if (named != null) {
      // Undated state cannot be put in order against the ring.
      if (state is! Event) return PeerPresence.unknown;
      if (state.eventId == named) {
        return memberships.isNotEmpty
            ? PeerPresence.live
            : PeerPresence.unknown;
      }
    }
    // Attributed to a device the way [callerPresence] attributes it.
    final speaksForEveryDevice =
        memberships.isEmpty && state.stateKey == callerId;
    if (!speaksForEveryDevice &&
        deviceId != null &&
        !_belongsToDevice(state, memberships, deviceId)) {
      return PeerPresence.unknown;
    }
    if (named == null) {
      return memberships.isNotEmpty ? PeerPresence.live : PeerPresence.gone;
    }
    return (state as Event).originServerTs.isAfter(ring.orderedAt)
        ? PeerPresence.gone
        : PeerPresence.unknown;
  }

  /// Whether a member state event is the work of one particular device.
  ///
  /// The membership's own `device_id` first; the state key only as a fallback,
  /// because the key has three shapes across MSC3757 and the per-device
  /// variants and matching it is guesswork where the field is not.
  static bool _belongsToDevice(
    StrippedStateEvent state,
    List<Object?> memberships,
    String deviceId,
  ) {
    var sawDeviceField = false;
    for (final m in memberships) {
      if (m is! Map) continue;
      final id = m['device_id'];
      if (id is String) {
        sawDeviceField = true;
        if (id == deviceId) return true;
      }
    }
    if (sawDeviceField) return false;
    return state.stateKey?.contains(deviceId) ?? false;
  }

  /// Whether [peerId] still holds a LIVE membership in the call this device
  /// is on.
  ///
  /// Deliberately narrower than [callerStillInCall], which answers "does this
  /// user claim a place in any call here" and is right for deciding whether a
  /// RINGING call still has a caller. This one decides whether a peer has
  /// LEFT the call in progress.
  ///
  /// EXPIRY is what does the work. The call id is the ROOM id by design --
  /// one direct message holds one live call -- so matching on it separates
  /// rooms, not calls, and a room accumulates a membership state event per
  /// device that keeps reading non-empty long after its call ended. Only a
  /// membership still being renewed belongs to somebody who is still here.
  /// Treat any new comparison on the call id as wrong by default: a stale row
  /// from an earlier call in the same room dismissing a live ring has shipped
  /// twice that way.
  ///
  /// Answers true when it cannot tell (no call of our own to compare
  /// against): the caller treats that as "no opinion" and falls back to the
  /// SFU, which is the pre-existing behaviour.
  /// Pins the call id these reads compare against, for tests that cannot
  /// stand up a real group call session.
  @visibleForTesting
  void adoptCallIdForTest(String callId) => _callIdForTest = callId;

  String? _callIdForTest;

  /// The call id this device's live call is under, or null when none is up.
  /// Read by the call clock reader to check that a writer's membership was
  /// for this call.
  String? get currentCallId => _current?.groupCallId ?? _callIdForTest;

  /// Whether a ring in this room could be a 1:1 call for us.
  ///
  /// `isDirectChat` reads `m.direct` account data, which at cold start -- the
  /// app woken by a call, or reloaded while one is ringing -- has not
  /// necessarily loaded yet. Treating "not known to be a DM" as "not a DM"
  /// dropped real calls at exactly the moment they matter, and the live ring
  /// stream never redelivers. A room with two people in it is a direct call
  /// whatever the account data has managed to say so far, and the member
  /// count comes from the room summary, which is there from the first sync.
  static bool couldRingHere(Room room) =>
      room.isDirectChat || room.summary.mJoinedMemberCount == 2;

  /// Kept for callers that only need "assume present unless proven otherwise".
  /// Anything that acts on a DEPARTURE should read
  /// [peerPresenceInCurrentCall] instead, because it can tell a retraction
  /// from a silence and those two mean opposite things.
  bool peerLiveInCurrentCall(Room room, String peerId, {DateTime? notBefore}) =>
      peerPresenceInCurrentCall(room, peerId, notBefore: notBefore) !=
      PeerPresence.gone;

  /// What the room's state says about [peerId] being in the call we are on.
  ///
  /// Three answers, not two, because "they retracted" and "they have not said
  /// anything yet" are opposites and the boolean above collapses them. Reading
  /// a retraction as silence is what made a deliberate hangup look like a
  /// crash; reading silence as a retraction would end calls that had only just
  /// begun, since state lags a join by seconds.
  PeerPresence peerPresenceInCurrentCall(
    Room room,
    String peerId, {
    DateTime? notBefore,
    DateTime? goneAfter,
  }) {
    final callId = _current?.groupCallId ?? _callIdForTest;
    if (callId == null) return PeerPresence.unknown;
    final states = room.states[EventTypes.GroupCallMember];
    if (states == null) return PeerPresence.unknown;
    final now = DateTime.now().millisecondsSinceEpoch;
    var sawTheirState = false;
    for (final state in states.values) {
      if (state.senderId != peerId) continue;
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      // State older than this call cannot speak for it. The call id is the
      // room id, so a membership another of their devices left standing when
      // it CRASHED in an earlier call looks exactly like a live one here, and
      // it outvoted the retraction their current device had just written --
      // the hangup read as a vanish again, one layer further down. Nothing in
      // this call can have been written before [notBefore], so anything that
      // was belongs to a call that is over.
      if (notBefore != null &&
          state is Event &&
          state.originServerTs.isBefore(notBefore)) {
        continue;
      }
      // A list they actually WROTE is an answer, including an empty one.
      // Hanging up rewrites this event to `memberships: []`, so treating the
      // empty list as "no opinion" read a deliberate departure as a vanish
      // and made the other side sit through a 20-second grace for someone who
      // had already gone. No opinion means never having seen them write one.
      //
      // PRESENCE is read first, and from every event that passed the
      // staleness floor. The caller joined before we answered, so their live
      // membership is older than our join -- gating the whole event on the
      // departure floor below skipped it, presence fell to "cannot see", and
      // the remembered sighting turned that into "gone". Calls died two
      // seconds after being answered.
      for (final m in memberships) {
        if (m is! Map) continue;
        if (m['call_id'] != callId) continue;
        final expires = m['expires_ts'];
        if (expires is! int) return PeerPresence.live;
        if (expires > now) return PeerPresence.live;
      }
      // Only a departure written since WE joined can be a departure from THIS
      // call. Presence may predate our join; a retraction cannot, because it
      // ends the call that was live when it was written. Counting an older one
      // meant a redial moments after hanging up read the PREVIOUS call's
      // retraction as this call's.
      if (goneAfter != null &&
          state is Event &&
          state.originServerTs.isBefore(goneAfter)) {
        continue;
      }
      sawTheirState = true;
    }
    // Nothing live of theirs for THIS call. If they wrote state at all, that
    // is them gone; if they never did, we genuinely cannot tell.
    return sawTheirState ? PeerPresence.gone : PeerPresence.unknown;
  }

  /// Whether the call our [ownMembershipEventId] belongs to is still being
  /// held by somebody ELSE.
  ///
  /// What decides whether a standing "Return to call" offer still means
  /// anything. An offer is a promise that there is something to return to,
  /// and once the other person has gone the promise is false -- on a real
  /// phone that banner sat there long after the call was over, inviting the
  /// learner into an empty room.
  ///
  /// Reads the call id out of OUR own membership event, then asks whether any
  /// other user holds a live membership for that same call. Deliberately
  /// call-scoped and expiry-aware, for the reason [peerLiveInCurrentCall]
  /// states: a room accumulates a membership per device, and the broad read
  /// answers "yes" for ever.
  /// Kept for callers that only need "assume the call is still there unless
  /// proven otherwise". Anything that WITHDRAWS an offer must read
  /// [callHoldByAnother] instead, for the reason stated there.
  bool callStillHeldByAnother(
    Room room,
    String ownMembershipEventId, {
    DateTime? notBefore,
  }) =>
      callHoldByAnother(room, ownMembershipEventId, notBefore: notBefore) !=
      CallHold.over;

  /// The earliest a membership can have been written and still belong to the
  /// call this device joined at [ourJoin].
  ///
  /// One ring lifetime earlier, because the person who CALLED us was already
  /// in the call while our phone was ringing -- their membership is older than
  /// our answer by however long we took to pick up, and a floor set at our own
  /// join throws it away. That is not hypothetical: it read the caller, who
  /// was sitting in the call waiting, as nobody, and withdrew the Return offer
  /// the moment it appeared. A ring cannot outlive its lifetime, so nothing
  /// older than that can belong to the call it invited us to.
  ///
  /// A device that JOINS a call already under way ([joinedUnderWay]: a
  /// learner moving the call to another device, a rejoin; client#9173) was not
  /// invited by a ring, and the other person's membership is only rewritten
  /// when the SDK refreshes it, every [membershipRefreshEvery] -- so it can be
  /// nearly that old. A one-ring floor skipped it, read the person sitting in
  /// the call as gone, and the device that had just joined hung up two seconds
  /// later. Only that case reaches back one refresh plus slack; a placed or
  /// answered call keeps the tighter ring floor, so a leftover of an earlier
  /// call is still screened out there.
  static DateTime? callFloorFrom(
    DateTime? ourJoin, {
    bool joinedUnderWay = false,
  }) => ourJoin?.subtract(
    joinedUnderWay
        ? membershipRefreshEvery + _refreshSlack
        : CallNotification.lifetime,
  );

  /// How often the SDK rewrites a device's call membership
  /// (`VoipTimeouts.updateExpireTsTimerDuration`, which this app does not
  /// override).
  static const membershipRefreshEvery = Duration(minutes: 2);
  static const _refreshSlack = Duration(seconds: 30);

  /// Whether anybody ELSE is still holding the call our membership belongs to.
  ///
  /// Three answers, for the third time in this file and for the same reason:
  /// "nobody is holding it" and "we cannot see any call state yet" are
  /// opposites, and a boolean makes them the same. This read runs at STARTUP,
  /// against a client that is still filling in room state, and a withdrawal
  /// on the second answer takes down the offer -- and the breadcrumb behind
  /// it -- for a call that is alive and waiting.
  CallHold callHoldByAnother(
    Room room,
    String ownMembershipEventId, {
    DateTime? notBefore,
  }) {
    final states = room.states[EventTypes.GroupCallMember];
    if (states == null || states.isEmpty) return CallHold.unknown;
    final me = client.userID;
    String? callId;
    for (final state in states.values) {
      if (state is! Event) continue;
      if (state.eventId != ownMembershipEventId) continue;
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      for (final m in memberships) {
        if (m is Map && m['call_id'] is String) callId = m['call_id'] as String;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final state in states.values) {
      if (state is! Event) continue;
      if (state.senderId == me) continue;
      // Nothing written before this call began can prove it is still being
      // held. The reload this offer exists for is exactly when our own event
      // has been emptied, so the call-scoped filter below goes quiet -- and
      // with the call id being the room id, another device's membership left
      // standing by a crash in an EARLIER call then read as somebody still on
      // this one, and the Return offer invited the learner into an empty room
      // until that stale membership expired.
      if (notBefore != null && state.originServerTs.isBefore(notBefore)) {
        continue;
      }
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      for (final m in memberships) {
        if (m is! Map) continue;
        // Call-scoped WHEN WE CAN: our own membership event names the call,
        // but the reload this offer exists for is exactly when the server may
        // already have emptied it -- and requiring it then withdrew the offer
        // the instant it appeared. Without a call id, "somebody else is still
        // on a call in this room" is the honest answer, and in a direct chat
        // there is only one call to be on.
        if (callId != null && m['call_id'] != callId) continue;
        final expires = m['expires_ts'];
        if (expires is! int || expires > now) return CallHold.held;
      }
    }
    // Somebody else's state is here and none of it holds this call. That is
    // an answer; an empty room state map, above, is not.
    return CallHold.over;
  }

  /// Leaves a call this device is no longer joined to.
  ///
  /// After a reload the session is gone but the membership it wrote is still
  /// standing, and the other person is watching their grace run down. Saying
  /// "no, I am not coming back" has to retract that membership, or they wait
  /// out the whole window for someone who already decided. Writes the state
  /// key the membership event itself carries, because that is the only way
  /// to name it without a session to ask.
  Future<bool> abandonCall(Room room, String ownMembershipEventId) async {
    final states = room.states[EventTypes.GroupCallMember];
    if (states == null) return false;
    for (final state in states.values) {
      if (state is! Event) continue;
      if (state.eventId != ownMembershipEventId) continue;
      final stateKey = state.stateKey;
      if (stateKey == null) return false;
      try {
        await client.setRoomStateWithKey(
          room.id,
          EventTypes.GroupCallMember,
          stateKey,
          {'memberships': <Map<String, Object?>>[]},
        );
        return true;
      } catch (e, s) {
        Logs().w('Could not leave the call we were offered back', e, s);
        return false;
      }
    }
    return false;
  }

  /// When the membership event [eventId] was written, if it is still in the
  /// room's state.
  ///
  /// What a rejoined session uses to keep the call's clock running. Rejoining
  /// started the timer at zero, so a learner who refreshed watched 0:00 while
  /// the other side read 4:12 -- the same call, two answers.
  DateTime? membershipWrittenAt(Room room, String eventId) {
    final states = room.states[EventTypes.GroupCallMember];
    if (states == null) return null;
    for (final state in states.values) {
      if (state is! Event) continue;
      if (state.eventId == eventId) return state.originServerTs;
    }
    return null;
  }

  /// Whether [eventId] is one of [userId]'s CURRENT membership state events.
  ///
  /// The discriminator between a STALE ring (replayed from before a reload,
  /// naming a membership that has since been rewritten or emptied) and a LIVE
  /// one. Asked this way round -- "is the ring's event still current" --
  /// because a sender can hold SEVERAL state keys (per-device and legacy
  /// shapes), and picking "the" current one would compare the ring against
  /// whichever the map yielded first; a live ring must match whichever entry
  /// is genuinely its own.
  bool membershipEventIsCurrent(Room room, String userId, String eventId) {
    final memberStates = room.states[EventTypes.GroupCallMember];
    if (memberStates == null) return false;
    for (final state in memberStates.values) {
      if (state is! Event) continue;
      if (state.senderId != userId) continue;
      if (state.eventId != eventId) continue;
      final memberships = state.content['memberships'];
      if (memberships is List && memberships.isNotEmpty) return true;
    }
    return false;
  }

  /// Whether [userId]'s device [deviceId] holds a LIVE call membership in
  /// [room] right now: a membership naming that device that has not expired.
  ///
  /// Asked of the DEVICE, not of one membership event (client#9173). The SDK
  /// rewrites a device's membership every couple of minutes to push its
  /// `expires_ts` forward, and each rewrite is a new state event with a new
  /// id -- so "is THIS event id still current" stops being true two minutes
  /// into every call, while the device is still in it. One live call per
  /// direct chat, so a live membership in this room is this call's.
  bool deviceHoldsLiveMembership(Room room, String userId, String deviceId) =>
      liveMembershipIn(
        room.states[EventTypes.GroupCallMember]?.values ?? const [],
        userId,
        deviceId,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );

  /// The rule behind [deviceHoldsLiveMembership], pure for tests.
  @visibleForTesting
  static bool liveMembershipIn(
    Iterable<StrippedStateEvent> memberStates,
    String userId,
    String deviceId, {
    required int nowMs,
  }) {
    for (final state in memberStates) {
      if (state.type != EventTypes.GroupCallMember) continue;
      if (state.senderId != userId) continue;
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      for (final m in memberships) {
        if (m is! Map || m['device_id'] != deviceId) continue;
        final expires = m['expires_ts'];
        if (expires is! int || expires > nowMs) return true;
      }
    }
    return false;
  }

  /// Whether ANOTHER device of this account has joined the call [ring] is
  /// for.
  ///
  /// A phone and a laptop both ring. Answering on one has to stop the other,
  /// and nothing said so: a decline is not sent when you ANSWER, so the
  /// second device went on offering a call that had already been picked up
  /// until its ring simply timed out. The evidence is our own membership
  /// appearing for that call from a device that is not this one -- no new
  /// message, and it cannot be faked by a stale row because it is scoped to
  /// the call the ring names and to memberships that have not expired.
  bool answeredOnAnotherDevice(Room room, DateTime ringSentAt) {
    final me = client.userID;
    final myDevice = client.deviceID;
    if (me == null || myDevice == null) return false;
    return answeredElsewhereIn(
      room.states[EventTypes.GroupCallMember]?.values ?? const [],
      me: me,
      myDevice: myDevice,
      ringSentAt: ringSentAt,
      now: DateTime.now(),
    );
  }

  /// [answeredOnAnotherDevice], read from member state however it was
  /// fetched, for the closed-app ring watcher.
  static bool answeredElsewhereIn(
    Iterable<StrippedStateEvent> memberStates, {
    required String me,
    required String myDevice,
    required DateTime ringSentAt,
    required DateTime now,
  }) {
    for (final state in memberStates) {
      if (state is! MatrixEvent) continue;
      if (state.type != EventTypes.GroupCallMember) continue;
      if (state.senderId != me) continue;
      // WRITTEN AFTER THE RING. The call id cannot answer this question: it
      // is the ROOM id by design -- one direct message holds one live call --
      // so every call this room has ever had shares it, and every browser
      // login leaves another device's row behind. Matching on the id alone
      // read those old rows as "somebody answered" and dismissed incoming
      // rings the instant they arrived, which made calls unanswerable.
      // A membership written after the ring went out cannot be stale.
      if (!state.originServerTs.isAfter(ringSentAt)) continue;
      final memberships = state.content['memberships'];
      if (memberships is! List) continue;
      for (final m in memberships) {
        if (m is! Map) continue;
        if (m['device_id'] == myDevice) continue;
        final expires = m['expires_ts'];
        if (expires is! int || expires > now.millisecondsSinceEpoch) {
          return true;
        }
      }
    }
    return false;
  }

  /// Fires whenever this account's OWN call membership in [room] changes --
  /// which is how a device learns that another of its siblings answered.
  Stream<void> ownPresenceChanges(Room room) => client.onRoomState.stream.where(
    (update) =>
        update.roomId == room.id &&
        update.state.type == EventTypes.GroupCallMember &&
        update.state.senderId == client.userID,
  );

  /// Every member state event [callerId] writes in [room], as it is applied
  /// and in order -- the payload, not just the fact of a change. Room state
  /// keeps only the newest event per key, so anything that must judge each
  /// write (a membership that was live for a moment before its retraction in
  /// the same sync) has to read it from here rather than from `room.states`.
  Stream<StrippedStateEvent> callerStateUpdates(Room room, String callerId) =>
      client.onRoomState.stream
          .where(
            (update) =>
                update.roomId == room.id &&
                update.state.type == EventTypes.GroupCallMember &&
                update.state.senderId == callerId,
          )
          .map((update) => update.state);

  /// Rings that arrived while this device was not listening.
  ///
  /// [incomingRings] is a LIVE stream. A ring that landed before the page was
  /// reloaded never comes through it again — the learner could watch their
  /// phone ring, reload, and have no way left to answer. This reads them back
  /// out of the timeline that is already on disk.
  ///
  /// Bounded twice over: only direct rooms whose last event falls inside the
  /// longest lifetime a ring may have are opened at all, and the scan of each
  /// stops at the same cutoff. A ring is replayed only if it would still ring
  /// now, this account did not already turn it down, and the caller is still
  /// there — a ring whose caller has gone is a call that is already over.
  Future<List<IncomingCallNotification>> ringsMissed() async {
    // The same wait the rejoin scan makes, for the same reason and the same
    // race: this runs once at startup, which is exactly when the client is
    // still reading its room list out of the database after the reload this
    // scan exists for. Losing that race means iterating NO rooms and finding
    // no ring -- so a learner who reloads while their phone is ringing is
    // never offered the call again, and the caller rings out. Silent, because
    // an empty room list is indistinguishable from nobody calling.
    try {
      await client.roomsLoading;
    } catch (e, s) {
      Logs().w('Could not wait for the room list', e, s);
    }
    final now = DateTime.now();
    final cutoff = now.subtract(CallNotification.maxLifetime);
    final missed = <IncomingCallNotification>[];
    for (final room in client.rooms) {
      if (!couldRingHere(room)) continue;
      // Only a room that is KNOWN to be too old is skipped. A room whose last
      // event has not been worked out yet is still opened: treating unknown as
      // old would silently drop the call this whole method exists to recover.
      // No cheap freshness pre-filter here, and there cannot be one built on
      // `lastEvent`: that getter only reports the event types a room LIST can
      // display, and a call notification is not one of them. So in the very
      // rooms this scan exists for -- where a ring is the newest thing that
      // happened -- `lastEvent` reports the last ordinary message instead,
      // which in a room people mostly CALL in can be hours old. The filter
      // then skipped exactly the room holding the ring, and a learner who
      // reloaded while their phone was ringing was never offered the call
      // again. A pre-filter that cannot see the thing being searched for is
      // not an optimisation, it is a silent miss.
      //
      // The cost is one timeline load per direct chat at startup, bounded by
      // how many direct chats the learner has. If that ever matters, the
      // answer is a filter the SERVER applies, not a blind local guess.
      // Call membership is state, and a room the learner has not opened is
      // loaded only partially. Without this the caller would read as absent —
      // and an absent caller is taken as a call already over, which would
      // silence exactly the ring being recovered.
      try {
        await room.postLoad();
      } catch (e, s) {
        Logs().w('Could not load the state of ${room.id}', e, s);
      }
      Timeline timeline;
      try {
        timeline = await room.getTimeline();
      } catch (e, s) {
        Logs().w('Could not reread ${room.id} for missed calls', e, s);
        continue;
      }
      try {
        // Both are gathered in one pass, newest first, because a decline is
        // only meaningful against a ring seen in the same window.
        final declined = <String>{};
        final rings = <IncomingCallNotification>[];
        for (final event in timeline.events) {
          if (event.originServerTs.isBefore(cutoff)) break;
          if (event.type == PangeaEventTypes.callDecline &&
              event.senderId == client.userID) {
            final target = declineTargetOf(event);
            if (target != null) declined.add(target);
            continue;
          }
          if (event.type != PangeaEventTypes.callNotification) continue;
          rings.add(
            IncomingCallNotification(
              event: event,
              myUserId: client.userID ?? '',
              alreadyJoined: isBusy,
            ),
          );
        }
        for (final ring in rings) {
          if (!ring.shouldRing(now)) continue;
          if (declined.contains(ring.event.eventId)) continue;
          // Against the DEVICE that rang, for the reason the live watcher
          // uses it: another of their devices with a stale membership would
          // otherwise revive a ring its owner had already cancelled.
          //
          // Suppressed only on the answer that says they are GONE. This scan
          // runs at cold start, when room state is exactly what has not
          // loaded yet, and collapsing "cannot see" into "not there" dropped
          // live incoming calls: the caller rang on, the callee saw nothing,
          // and it was written down as a missed call. The ring's own lifetime
          // is the safety bound on being wrong the other way.
          if (callerPresence(
                room,
                ring.event.senderId,
                deviceId: ring.senderDeviceId,
              ) ==
              PeerPresence.gone) {
            continue;
          }
          missed.add(ring);
        }
      } catch (e, s) {
        Logs().w('Could not read missed calls out of ${room.id}', e, s);
      } finally {
        timeline.cancelSubscriptions();
      }
    }
    return missed;
  }

  /// Calls this DEVICE was still on when it was last alive.
  ///
  /// A live, unexpired call membership of our own in a direct room is the
  /// trace a mid-call reload leaves behind. It is the OFFER heuristic only --
  /// membership is never liveness in this codebase, and its age says nothing
  /// about when the reload happened, because it is written at call START. The
  /// truth about whether the call still exists is the join itself: the rejoin
  /// waits briefly for the peer in the SFU roster and leaves quietly if the
  /// room is empty.
  /// The slack the SDK gives an expiry before believing it, so a device slow
  /// to renew is not read as gone. Mirrored here because this scan reads the
  /// raw state on purpose -- see below.
  static const _expiryBuffer = Duration(minutes: 1);

  Future<List<RejoinOffer>> rejoinOffers() async {
    if (_disposed) return const [];
    // The scan runs once, at startup -- exactly when the client is still
    // reading its room list out of the database after the reload this scan
    // exists for. Racing that load and losing returned an empty room list
    // and no offer, nondeterministically. Waiting is cheap and bounded: the
    // load is local.
    try {
      await client.roomsLoading;
    } catch (e, s) {
      Logs().w('Could not wait for the room list', e, s);
    }
    if (_disposed) return const [];

    // The breadcrumb FIRST. On a server with working delayed events, a dead
    // device's membership is retracted within seconds of its heartbeat
    // stopping -- racing, and often beating, this very scan. The breadcrumb
    // is the call's own local trace: written when it became a conversation,
    // erased only by its clean teardown, refresh-proof and answerable only
    // to its own age bound. Membership remains the fallback for a device
    // whose local storage did not survive.
    final crumb = await CallBreadcrumb.read(client.clientName);
    if (crumb != null) {
      final room = client.getRoomById(crumb.roomId);
      // Deliberately NOT re-checked as a direct chat: only a direct-chat call
      // ever writes the crumb, and m.direct lives in account data that may
      // not have loaded this early in the boot -- re-deriving the writer's
      // guarantee here made the offer vanish on exactly the starts it exists
      // for. The room merely has to exist.
      if (room != null) {
        return [
          RejoinOffer(
            room: room,
            membershipEventId: crumb.membershipEventId,
            since: crumb.at,
            video: crumb.video,
          ),
        ];
      }
    }
    final me = client.userID;
    final device = client.deviceID;
    if (me == null || device == null) return const [];
    final horizon = DateTime.now()
        .subtract(_expiryBuffer)
        .millisecondsSinceEpoch;
    final offers = <RejoinOffer>[];
    for (final room in client.rooms) {
      if (!couldRingHere(room)) continue;
      // Membership is state, and a room the learner has not opened is loaded
      // only partially -- without this the membership this scan exists to find
      // reads as absent.
      try {
        await room.postLoad();
      } catch (e, s) {
        Logs().w('Could not load the state of ${room.id}', e, s);
      }
      // Raw state, NOT the SDK's membership helper: that helper needs VoIP,
      // and VoIP() is not inert -- it scans every joined room and can fire
      // call handlers on construction. This scan runs at every app start, and
      // an account that was not in a call must not pay that. Matched on the
      // state event's SENDER, like every other membership read here, because
      // the state key has three shapes and only the sender is common to all.
      final memberStates = room.states[EventTypes.GroupCallMember];
      if (memberStates == null) continue;
      for (final state in memberStates.values) {
        // Stripped state carries no event id, and the id IS the offer's value:
        // it is the call's standing identity, handed to the rejoined session.
        if (state is! Event) continue;
        if (state.senderId != me) continue;
        final memberships = state.content['memberships'];
        if (memberships is! List) continue;
        final mine = memberships.any((m) {
          if (m is! Map) return false;
          if (m['device_id'] != device) return false;
          final expires = m['expires_ts'];
          return expires is int && expires >= horizon;
        });
        if (!mine) continue;
        offers.add(RejoinOffer(room: room, membershipEventId: state.eventId));
        break;
      }
    }
    return offers;
  }

  /// The notification a decline points back at, or null if it points at nothing.
  String? declineTarget(Event event) => declineTargetOf(event);

  /// [declineTarget] for a bare event, for the closed-app ring watcher.
  static String? declineTargetOf(MatrixEvent event) {
    final relation = event.content['m.relates_to'];
    if (relation is! Map || relation['rel_type'] != 'm.reference') return null;
    final id = relation['event_id'];
    return id is String ? id : null;
  }

  /// Announces this device as a participant, so the peer sees us in the call.
  ///
  /// Separate from [join] because the two are not simultaneous by design: media
  /// comes up in between, so a peer never sees a participant who cannot yet be
  /// heard.
  Future<String?> announce() async {
    _stopIfDisposed();
    final session = _current;
    if (session == null) return null;

    // Never publish a membership while a leave that would retract it is still
    // in flight. The session is fetched by room, so a redial lands on the same
    // object a stalled leave still holds; if this enter wrote its membership and
    // that leave then finally landed, the leave would take the fresh call's
    // membership back — the peer would watch us walk out of a call we had only
    // just joined. Waiting here orders the two: the enter follows the leave.
    //
    // BOUNDED, though. `_leaving` can hold a raw session.leave() that never
    // answers — its own waiter in retract() only timed out, it did not stop the
    // call. Waiting on it without a limit would strand this new call in
    // connecting with its microphone already open (media.connect ran before
    // this) until something tore it down by hand, and the record's `settled`
    // would wait for ever too. So past the window the enter goes ahead: the rare
    // cost is that stale leave landing late and retracting this membership,
    // which is recoverable, where a call held open for ever is not.
    final pendingLeave = _pendingLeaves;
    if (pendingLeave != null) {
      _stopIfDisposed();
      Logs().i('Holding the membership until every pending leave finishes');
      try {
        await pendingLeave.timeout(_leaveWithin);
      } catch (_) {
        // Settled, timed out, or failed — in every case the enter below may now
        // proceed. Its retract path owns any failure of the leave itself.
      }
      _stopIfDisposed();
      // AN AWAIT IS A PLACE A DECISION CAN BE SUPERSEDED. The session was read
      // before that wait, and the wait is bounded by seconds — long enough for
      // a hangup to run a whole retract inside it. Entering afterwards would
      // publish a membership on a call the service is no longer tracking, and
      // the next retract would find nothing to leave and report a success it
      // had not achieved: the peer keeps seeing us in a call we have left,
      // until it expires minutes later.
      //
      // What is re-established is not just WHICH session this is but whether it
      // is still WANTED; see [announceStillHolds] for why identity alone says
      // less than it looks like it says.
      if (!announceStillHolds(
        isCurrent: identical(_current, session),
        retractInFlight: _retracting != null,
        membershipAbandoned: _abandonedMembership,
      )) {
        Logs().i('The call ended while its membership was waiting to be sent');
        return null;
      }
    }

    // A call adopts only its OWN enter, and it returns the id ITS OWN enter
    // published — never a shared service slot. The signal for "in flight" is
    // this future, not the session's state: with the LiveKit backend enter()
    // runs straight from an initialized state to `entered` and never publishes
    // an intermediate `entering`, so reading the state to spot a running enter
    // would spot nothing.
    //
    // The enter found here is not necessarily this call's. An enter OUTLIVES
    // its call — retracting waits [_settleEnterWithin] for one and then leaves —
    // and sessions are fetched by room, so a REDIAL can arrive to find the
    // previous call's enter still settling. Awaiting THAT and returning its
    // result gave the new call the previous call's membership id. So a foreign
    // enter is neither awaited nor adopted: a new call publishes its OWN
    // membership. [_enteringOwner] is what tells this call's enter from an
    // earlier one's.
    final owner = _anchorOwner;
    final ourEnter = (_entering != null && _enteringOwner == owner)
        ? _entering
        : null;
    if (ourEnter != null) {
      // This call's own enter is already running: a re-entrant announce, which
      // waits for that enter rather than starting a second that would
      // double-write the membership, and returns the id THAT enter published.
      final published = await ourEnter.timeout(_announceWithin);
      _stopIfDisposed();
      return _anchorOrThrow(published);
    }
    if (session.state == GroupCallState.entered) {
      // A prior announce for THIS call already entered and returned; hand back
      // the membership it published rather than entering again (which throws on
      // an entered session). Reached only if announce is called twice for one
      // call — it is not today, but the guard keeps the throw below meaning
      // exactly one thing.
      final existing = _anchorFor(owner);
      if (existing != null) {
        _stopIfDisposed();
        return existing;
      }
      // F1. A redial was handed a session an EARLIER call left `entered`: that
      // call's leave failed part-way (its backend dispose threw before the
      // registry removal), so the session stayed in the registry with
      // `_leaving` set. This call can publish no membership on it — entering an
      // entered session throws, and the stuck session refuses fresh writes — so
      // it has NO anchor of its own. FAIL LOUDLY rather than proceed keyless: a
      // call that reaches recording with no key drops its whole transcript in
      // silence. The throw unwinds the call through its ordinary teardown, and
      // that teardown retracts.
      _stopIfDisposed();
      throw StateError(
        'the redial was handed a session an earlier call left entered; it '
        'cannot publish its own membership and has no anchor',
      );
    }

    // This call performs its own enter and returns the id THAT write published.
    //
    // Held so a retract cannot overtake it. Leaving while the enter write is
    // still in flight let that write land afterwards, advertising a membership
    // with nothing left tracking it — and this SDK's memberships stand for
    // minutes. [_anchorOn] mirrors the id into the service's owner-gated slot
    // for [membershipEventIdIn]; the value THIS call keys on is the one returned
    // below, so a redial superseding this call mid-enter cannot cost it the
    // membership its own write published.
    final entering = _entering = session.enter().then((id) {
      _anchorOn(owner, id);
      return id;
    });
    _enteringOwner = owner;
    // Released when the enter itself finishes, NOT when this stops waiting for
    // it. Clearing it on the way out of a timeout let a retract go ahead without
    // waiting, and the leave could then be overtaken by an enter that landed
    // afterwards — advertising a membership with nothing left to take it back,
    // for the minutes it takes to expire.
    unawaited(
      entering
          .whenComplete(() {
            if (identical(_entering, entering)) {
              _entering = null;
              _enteringOwner = null;
            }
          })
          .onError((Object _, StackTrace _) => null),
    );
    // Bounded like every other network step in a call's life. Announcing is
    // awaited by the whole of coming up, and coming up is what the RECORD waits
    // on — so an enter that never answered meant the call was never written and
    // every word of it went uncredited, long after the learner had closed the
    // screen.
    final String? published;
    try {
      published = await entering.timeout(_announceWithin);
    } catch (e, s) {
      // A FAILED ENTER IS NOT "NO CALL". The SDK writes the membership FIRST and
      // only then runs the rest of entering — the member-state fan-out, the peer
      // setup, the delegate's own handling — so a throw from any of those, and a
      // timeout just the same, leaves a membership that may well be live in the
      // room with its refresh timer already armed. What is lost is only the id
      // it was written under.
      //
      // Rethrown unchanged, which is what keeps that true downstream: the
      // failure unwinds the call through its ordinary teardown, and that
      // teardown RETRACTS. Swallowing it here would report a call that never
      // started and leave the membership standing for the minutes it takes to
      // expire, with the peer still watching us sit in it.
      Logs().w(
        'The join failed after it may already have published a membership; '
        'this call cannot name one, and its teardown must still retract',
        e,
        s,
      );
      rethrow;
    }
    // A logout can land inside the wait above, and answering afterwards would
    // hand a call's identity to a service the account has already been torn out
    // of — the same check every other await in this file is followed by.
    _stopIfDisposed();
    // The id THIS call's own enter published, held per-call by the caller. NOT
    // the service slot: an enter can complete for a call a redial has
    // superseded, and this call keeps the membership IT wrote while the redial
    // keeps its own — the two calls each hold their own id, which is what makes
    // the single shared slot unable to lose either.
    return _anchorOrThrow(published);
  }

  /// A live call's anchor, or a loud failure. NO CALL REACHES RECORDING WITHOUT
  /// AN ANCHOR: when a call performed its own enter but that enter wrote no
  /// membership (a leave in flight on a reused session suppressed it), the call
  /// has no key for its transcript or card and MUST fail rather than record
  /// keyless. The throw unwinds it through the same teardown as the
  /// already-entered branch, which retracts. This is a stated failure made loud
  /// — the alternative, returning null, let the call go on and record under no
  /// key, and the transcript was then lost downstream in silence.
  String _anchorOrThrow(String? published) {
    if (published != null) return published;
    throw StateError(
      'the join published no membership; this call has no anchor',
    );
  }

  /// Whether the call [announce] read before waiting is still one this service
  /// wants a membership published for.
  ///
  /// Identity is necessary and NOT sufficient, because [_current] outlives the
  /// decision to leave: [retract] captures the session, issues the leave, and
  /// clears [_current] only in a `finally` once that leave has finished — and
  /// when the leave was given up on it does not clear it at all, which is what
  /// leaves a later retry something to retry WITH. So for the whole time this
  /// call's own hangup is leaving the session, and afterwards if that hangup
  /// failed, an identity check sees the session it read and says yes.
  ///
  /// Entering there puts an `enter()` beside a `leave()` for the SAME session,
  /// and whichever lands last decides what the peer sees: a membership
  /// resurrected after a hangup the learner watched succeed, or a fresh
  /// membership taken straight back off them.
  ///
  /// The other way a session stops being current — a join abandoned in
  /// [_stopIfSuperseded] — is covered by identity alone: that path leaves a
  /// session only when it is NOT the current one (see
  /// [releasesAbandonedSession]), so it never leaves the one an announce holds.
  ///
  /// [membershipAbandoned] cannot be a leftover from an earlier call: [join]
  /// discards an abandoned membership, with the session it belongs to, before
  /// any new call can be made.
  @visibleForTesting
  static bool announceStillHolds({
    required bool isCurrent,
    required bool retractInFlight,
    required bool membershipAbandoned,
  }) => isCurrent && !retractInFlight && !membershipAbandoned;

  /// Retracts our membership and tears the session down.
  ///
  /// The session is released only once leaving has actually succeeded. Clearing
  /// it first would discard the only handle able to retry, so a failed retract
  /// would leave the membership advertised with nothing left that could take it
  /// back.
  ///
  /// Idempotent and safe to race: concurrent callers join the same attempt
  /// rather than each sending their own leave.
  /// Returns whether the membership was actually taken back.
  ///
  /// The session is released either way: the membership expires on its own, and
  /// refusing every future call to preserve a retry nothing will invoke would
  /// lock the learner out of calling over a failure they cannot see. But the
  /// caller is told, because silently reporting success meant the one retry that
  /// could have helped never happened.
  ///
  /// A MEMOIZED IN-FLIGHT FUTURE IS CLEARED BY THE CODE THAT ASSIGNS IT, NEVER
  /// FROM INSIDE THE BODY IT MEMOIZES. An async body runs synchronously until
  /// its first await, and this one has a path that returns without ever
  /// awaiting -- there is nothing to retract. On that path the body, its
  /// `finally` included, finishes BEFORE `??=` has assigned anything: the clear
  /// ran against a latch that was still null, and the finished future was
  /// latched afterwards with nothing left able to clear it. Every later retract
  /// then answered from it -- true, immediately, having left nothing -- so the
  /// membership stayed advertised, [_current] was never released, and this
  /// account read as busy for the rest of its life: every call refused, every
  /// ring auto-declined.
  ///
  /// `whenComplete` on the assigning side cannot lose that race. The callback
  /// is scheduled as a microtask, which cannot run before the assignment
  /// expression it is part of has finished.
  Future<bool> retract() =>
      _retracting ??= _retract().whenComplete(() => _retracting = null);

  Future<bool> _retract() async {
    final session = _current;
    try {
      if (session == null) return !_abandonedMembership;
      // Never leave before the enter it undoes has landed — but not for ever.
      // Everything after this frees the microphone and the camera, so a join
      // that is stuck would otherwise leave them open for as long as it hung.
      try {
        await _entering?.timeout(_settleEnterWithin);
      } catch (_) {}
      // Retried here, holding the session, because releasing it first left
      // nothing to retry WITH — a later attempt would find nothing to leave and
      // report success it had not achieved. The SDK's own leave() also stops
      // short of cleaning up when its first write throws, so the same session is
      // what a retry has to reach.
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          if (attempt > 0) await Future.delayed(Duration(seconds: attempt));
          // Bounded. Everything after this frees the microphone and the camera,
          // and a leave that never came back held them open for as long as it
          // hung — in a call the learner had already left.
          //
          // Kept, not dropped: giving up waiting does not stop it, and [_leave]
          // is what leaves the next call in this room something to wait for.
          await _leave(session).timeout(_leaveWithin);
          _abandonedMembership = false;
          return true;
        } on TimeoutException catch (e, s) {
          // Not retried. The retries above are for a write that FAILED, which
          // the next one may well not; one that never answered will not answer
          // any faster on a second ask, and asking again doubles the time the
          // microphone stays open.
          Logs().w('Retracting the call membership did not answer', e, s);
          break;
        } catch (e, s) {
          // A leave is judged by the state it PRODUCED, not by whether every
          // step of the SDK's sequence returned success. leave() writes the
          // emptied membership first and only then does its own bookkeeping;
          // when a later step throws, the write has already landed and the peer
          // has already watched us go — but everything after the throw is
          // skipped, and that unfinished teardown is what breaks the NEXT call
          // in this room. Retrying cannot help: the write it would repeat is
          // the part that already worked.
          if (_myMembershipEventId(session.room) == null) {
            Logs().w('Leave threw after the membership was already gone', e, s);
            await _finishAbortedLeave(session);
            _abandonedMembership = false;
            return true;
          }
          Logs().w('Retracting the call membership failed', e, s);
        }
      }
      // Given up on. The membership expires by itself, and holding the session
      // forever would refuse every later call over a failure the learner can
      // neither see nor act on.
      Logs().w('Gave up retracting the membership; it will expire');
      // Only while [_current] is still the session THIS retract captured, for
      // the reason spelled out in the `finally` below: a retract sleeps
      // between its retries, and a redial landing in that window is let past
      // join's guard by this very flag. Written unconditionally, a retract
      // that gives up AFTER that redial says "abandoned" about a call that is
      // up and being spoken on -- and the flag is service-wide, so `isBusy`
      // reads false on a live call (a second incoming call can interrupt it)
      // and the next `join` discards it as abandoned. The flag describes one
      // session; it is not ours to write once that session is not the one in
      // hand.
      //
      // Only the SET is guarded, deliberately. Clearing this flag is safe from
      // any caller -- it can only ever free a call that would otherwise be
      // wrongly refused. Guarding the clear the same way would strand a stale
      // `true` whenever [_current] had already moved on, and a stale `true`
      // against a live session is precisely the state that makes `isBusy` read
      // false on a call that is up.
      if (identical(_current, session)) _abandonedMembership = true;
      return false;
    } finally {
      // Released only when the membership was actually taken back. Keeping a
      // session whose leave failed is what gives a later attempt something to
      // retry WITH; a new call is not blocked by it, because join discards it.
      //
      // And only while [_current] is still the session THIS retract captured.
      // Identity is necessary here for the same reason [announceStillHolds]
      // needs more than identity on the other side: a retract outlives the
      // moment it read [_current]. It sleeps between its retries, and a redial
      // landing in that window is let past join's guard by the very abandoned
      // membership this attempt is retrying — so by the time this runs,
      // [_current] can be a call in another room that is up and being spoken
      // on. Clearing it there dropped that call out of the service: isBusy went
      // false with the call still running, a second incoming call could
      // interrupt it, and nothing was left able to retract it.
      if (!_abandonedMembership && identical(_current, session)) {
        _current = null;
        _claimedRoomId = null;
      }
    }
  }

  /// Finishes a `leave()` that wrote the membership away and then threw.
  ///
  /// Everything here is what `GroupCallSession.leave()` does AFTER the write —
  /// release the media backend, forget the session, clear the current call. The
  /// SDK skips all of it when its post-write bookkeeping throws, and a session
  /// left in the registry is what makes the next call in this room fail as
  /// though we were still busy in this one.
  ///
  /// Each step is guarded on its own: this runs because something already went
  /// wrong, so one step failing must not stop the rest. Best effort by design —
  /// the membership, which is what the peer actually reads, is already gone.
  Future<void> _finishAbortedLeave(GroupCallSession session) async {
    try {
      await session.backend.dispose(session);
    } catch (e, s) {
      Logs().w(
        'Releasing the call backend after an aborted leave failed',
        e,
        s,
      );
    }
    try {
      session.setState(GroupCallState.ended);
    } catch (e, s) {
      Logs().w('Ending the call session after an aborted leave failed', e, s);
    }
    // By identity rather than by key: it drops exactly this session however the
    // registry happens to key it, and VoipId is not part of the SDK's exports.
    voip.groupCalls.removeWhere((_, entry) => identical(entry, session));
    if (voip.currentGroupCID?.roomId == session.room.id) {
      voip.currentGroupCID = null;
    }
  }

  /// Tears the service down, retracting any membership it still holds.
  ///
  /// Dropping the session instead would leave this account advertised in a call
  /// until the state event expired, with nothing left able to retract it —
  /// account teardown reaches here while a call can still be live.
  Future<void> dispose() async {
    _disposed = true;
    // Stop feeding the coordinator first, then dispose it: cancel both sync
    // subscriptions so no new trigger arrives, then bump its disposal
    // generation so any in-flight pass initiates no further upload/send. The
    // cancels are fire-and-forget -- delivery stops the moment cancel() is
    // called, and the coordinator's own dispose already no-ops every trigger --
    // so dispose() does not await them and adds no event-loop turns to its own
    // teardown (a longer dispose would let an in-flight join's disposal
    // StateError surface before its awaiter attaches).
    final syncSubscription = _mergeSyncSubscription;
    _mergeSyncSubscription = null;
    if (syncSubscription != null) unawaited(syncSubscription.cancel());
    final syncStatusSubscription = _mergeSyncStatusSubscription;
    _mergeSyncStatusSubscription = null;
    if (syncStatusSubscription != null) {
      unawaited(syncStatusSubscription.cancel());
    }
    // Null when no call-audio signal ever brought the subsystem up this session.
    _mergeCoordinator?.dispose();
    // Drop anything buffered before readiness -- a disposed service replays
    // nothing.
    _pendingMergeTriggers.clear();
    // Cleared before the stream closes: the SDK's own listeners outlive this
    // service, and a late discovery would otherwise add to a closed controller.

    _focusRetry?.cancel();
    _focusRetry = null;
    try {
      await retract();
    } catch (e, s) {
      Logs().w('Could not retract the call membership during teardown', e, s);
    }
    _tokens.close();
    _discovery.close();
    // The SDK's VoIP has no dispose and its listeners are attached to the
    // client's own streams, so they are torn down when the client is disposed
    // on logout — which is when this runs. Dropping the reference is all this
    // layer can do; the ring and answer paths are the only things that build it,
    // so a receiver that only ever rings never constructs it at all.
    _voip = null;
    _focus = null;
    _resolving = null;
    // The collision alarm is per-process state for one account's calls; a new
    // login builds a fresh service, so nothing carries over, but clear it here
    // too so a disposed service holds no memory of ids it will never see again.
    _claimedAnchors.clear();
  }

  @visibleForTesting
  bool get hasJoinedSession => _current != null;

  /// Installs a joined session without going through the network join, so a
  /// test can exercise what retract does with one.
  @visibleForTesting
  void adoptSessionForTest(GroupCallSession session) {
    // A real [join] bumps the attempt before it marks the call begun; the test
    // shortcut must too, so each adopted call takes a DISTINCT [_anchorOwner]
    // and the per-call anchor binding is exercised rather than bypassed.
    ++_joinAttempt;
    _markCallBegun(session);
  }

  @visibleForTesting
  bool get voipConstructed => _voip != null;
}

/// Raised when this account is already in a call, or already joining one.
///
/// A distinct type because the caller has to tell it apart from a join that
/// failed: one that was refused never held the account's claim, and giving that
/// claim up on the way out would cancel somebody else's join.
class AlreadyInACall implements Exception {
  const AlreadyInACall();

  @override
  String toString() => 'This account is already in a call';
}

/// A call this device can offer to return to after a reload.
/// What room state says about anybody else still holding a call here.
enum CallHold {
  /// Somebody else's membership for this call is standing and unexpired.
  held,

  /// Their state is here and none of it holds this call.
  over,

  /// No call state to read yet. Not evidence of anything, and in particular
  /// not evidence that the call the breadcrumb points at has ended.
  unknown,
}

/// What room state says about somebody being in the call we are on.
enum PeerPresence {
  /// A membership of theirs for this call is standing and unexpired.
  live,

  /// They wrote state and none of it puts them in this call -- a retraction,
  /// or a membership that has expired. Positive evidence of a departure.
  gone,

  /// They have written nothing we can see. Not evidence of anything: state
  /// lags a join by seconds, and a room can hold nothing of theirs at all.
  unknown,
}

class RejoinOffer {
  final Room room;

  /// This device's own live membership event: the call's standing identity,
  /// carried into the rejoined session as its anchor rather than minting a
  /// new one for a call that already has one.
  final String membershipEventId;

  /// When this device was IN the call, from its breadcrumb. Null for offers
  /// recovered from the membership fallback. The arbitration line for rings
  /// in the same room: one sent BEFORE this moment belongs to the very call
  /// being offered back -- it rang, we answered, we died -- while one sent
  /// after is a genuine new call, which wins.
  final DateTime? since;

  /// Whether the call being returned to had video. Unknown for an offer
  /// recovered from state alone, which comes back as audio.
  final bool video;

  const RejoinOffer({
    required this.room,
    required this.membershipEventId,
    this.since,
    this.video = false,
  });
}

/// Routes the call-audio events in one [SyncUpdate]'s joined-room timelines to
/// the merge coordinator's two synced-event triggers.
///
/// Extracted from [CallService.handleSync] as a plain top-level function taking
/// the two callbacks -- rather than the coordinator itself -- so the dispatch
/// (which joined rooms, which event types, the `call_key` type-check) is
/// unit-tested against a hand-built [SyncUpdate] with no coordinator, Client or
/// CallService in play. [onHalf] fires for each `pangea.call_audio` half,
/// [onMerged] for each `pangea.call_audio_merged`, both with the event's own
/// room id and call key.
@visibleForTesting
void dispatchSyncedCallAudioEvents(
  SyncUpdate update, {
  required void Function(String roomId, String callKey) onHalf,
  required void Function(String roomId, String callKey) onMerged,
}) {
  final joined = update.rooms?.join;
  if (joined == null) return;
  for (final entry in joined.entries) {
    final roomId = entry.key;
    final events = entry.value.timeline?.events;
    if (events == null) continue;
    for (final event in events) {
      // Event content is Map<String, Object?>, so the call key is an untyped
      // Object? until proven a non-empty String: a missing or non-String one
      // names no call and is skipped, never routed as an empty key.
      final callKey = event.content['call_key'];
      if (callKey is! String || callKey.isEmpty) continue;
      if (event.type == CallAudioContent.relType) {
        onHalf(roomId, callKey);
      } else if (event.type == CallAudioMergedContent.relType) {
        onMerged(roomId, callKey);
      }
    }
  }
}

/// Detects a sync RECONNECT edge -- the client's sync loop dropped into
/// [SyncStatus.error] and has since returned to [SyncStatus.finished] -- so the
/// merge coordinator can re-run its in-flight attempts and re-scan its durable
/// index for events missed while offline.
///
/// The edge is NOT "the status immediately before finished was error". After a
/// failure the SDK runs a full sync loop (waitingForResponse -> processing ->
/// cleaningUp -> finished), so the status right before a recovering `finished`
/// is almost always `processing`, never `error`; requiring the immediate
/// predecessor to be `error` would make a reconnect essentially undetectable.
/// The transient in-between statuses are therefore ignored, and the edge is "a
/// `finished` reached after an `error` with no completed sync in between" --
/// which is why error -> processing -> finished DOES fire while
/// processing -> finished (no prior error) does not. [step] fires exactly once
/// per recovery: the following `finished` re-arms only if another `error`
/// intervenes.
///
/// Extracted so these exact semantics are unit-tested directly, without a
/// CallService or a live sync loop.
@visibleForTesting
class SyncReconnectDetector {
  /// The last SETTLED status seen -- only [SyncStatus.error] and
  /// [SyncStatus.finished] settle it; the transient statuses leave it be.
  SyncStatus? _lastSettled;

  /// Feeds one status; returns true exactly on the reconnect edge.
  bool step(SyncStatus status) {
    if (status != SyncStatus.error && status != SyncStatus.finished) {
      return false;
    }
    final reconnected =
        _lastSettled == SyncStatus.error && status == SyncStatus.finished;
    _lastSettled = status;
    return reconnected;
  }
}
