// Fakes and setup shared by the active_call_*_test.dart files, which test
// ActiveCall. Kept apart from the tests so CI's shards can run those files
// in parallel; one file of them all set the slowest shard's floor.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;
import 'package:matrix/matrix.dart' as matrix show Room;
import 'package:matrix/matrix.dart' hide Room;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_ownership.dart';
import 'package:fluffychat/routes/chat/calls/call_roster.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/capture_election.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

import 'package:pangea_call_capture/pangea_call_capture.dart'
    show CallForegroundControl;

/// Records the order every step ran in, which is the property under test: the
/// call comes up in one order and down in the reverse, and the failure paths
/// have to preserve that.
class Trace {
  final List<String> steps = [];
  void call(String step) => steps.add(step);
}

class FakeCalls extends CallService {
  /// Whether the PEER still claims a place in the call, per room state. The
  /// authority on departure: leaving retracts it, and the SFU's participant
  /// list can lag that by its whole retention window.
  bool peerMembershipPresent = true;

  /// When this device's own membership was written. A device that is IN a
  /// call can always date its own join, and a departure is only measured
  /// against that.
  DateTime? ourJoinAt = DateTime.now().subtract(const Duration(seconds: 5));

  /// When each membership event was written, BY EVENT ID, for the tests that
  /// need two of them to be different moments.
  ///
  /// The one answer this used to give every id made a stale anchor and a fresh
  /// one indistinguishable by construction: a floor derived from the previous
  /// call's membership and one derived from this call's came out identical, so
  /// nothing here could see the difference between them. Empty by default, so
  /// every test that does not care still gets [ourJoinAt] for any id.
  Map<String, DateTime> writtenAt = const {};

  @override
  DateTime? membershipWrittenAt(matrix.Room room, String eventId) =>
      writtenAt[eventId] ?? ourJoinAt;

  /// Whether the device that rang is still holding a call. False is the
  /// "they rang, gave up, and their ring is still valid" case.
  bool callerHoldsMembership = true;

  /// Set when a test needs the third answer for the CALLER: their state has
  /// not synced, which is neither calling nor gone.
  PeerPresence? callerPresenceOverride;

  @override
  PeerPresence callerPresence(
    matrix.Room room,
    String callerId, {
    String? deviceId,
  }) =>
      callerPresenceOverride ??
      (callerHoldsMembership ? PeerPresence.live : PeerPresence.gone);

  /// What room state says about the call the ring was sent from. Driven by
  /// the same knobs as [callerPresence]; the real reading -- the membership
  /// the ring names, ordered against the ring -- is pinned against real room
  /// state in call_service_test.dart.
  @override
  PeerPresence ringCallPresence(
    matrix.Room room,
    IncomingCallNotification ring,
  ) =>
      callerPresenceOverride ??
      (callerHoldsMembership ? PeerPresence.live : PeerPresence.gone);

  final _callerStateUpdates = StreamController<StrippedStateEvent>.broadcast();

  @override
  Stream<StrippedStateEvent> callerStateUpdates(
    matrix.Room room,
    String callerId,
  ) => _callerStateUpdates.stream;

  /// Whether anything is still waiting on the caller's membership to arrive.
  bool get watchingCallerState => _callerStateUpdates.hasListener;

  /// A member state event from the peer's ringing device.
  Event peerMember(String eventId, {required bool holding, DateTime? at}) =>
      Event(
        type: EventTypes.GroupCallMember,
        content: {
          'memberships': holding
              ? [
                  {'call_id': '!r:server', 'device_id': 'PEERDEVICE'},
                ]
              : const <Object?>[],
        },
        eventId: eventId,
        senderId: '@peer:server',
        originServerTs: at ?? DateTime.now(),
        stateKey: '_@peer:server_PEERDEVICE',
        room: matrix.Room(id: '!r:server', client: client),
      );

  /// One sync applying the caller's state events, the way the SDK applies
  /// them: each written to room state and announced in turn, synchronously,
  /// with the listeners running only after the whole batch. A re-read of
  /// room state from any listener therefore sees only [collapsed] -- the
  /// newest event per key -- while the payloads carry every event in order.
  Future<void> callerStateBatch(
    List<Event> events, {
    required PeerPresence collapsed,
  }) async {
    for (final event in events) {
      callerPresenceOverride = collapsed;
      _callerStateUpdates.add(event);
    }
    await pumpEventQueue();
  }

  /// Whether the membership a rejoin was offered against is still standing.
  /// False is the crashed-device case, where the server's delayed leave has
  /// already emptied it.
  bool anchorStillCurrent = true;

  @override
  bool membershipEventIsCurrent(
    matrix.Room room,
    String userId,
    String eventId,
  ) => anchorStillCurrent;

  /// Set when a test needs the third answer: state that has not synced yet,
  /// which is neither presence nor departure.
  PeerPresence? peerPresenceOverride;

  /// The floors the call passed down on the last presence read.
  ///
  /// RECORDED, not acted on. Re-implementing the real filter here would make
  /// the test agree with a copy of the code it is testing; what the call is
  /// answerable for is the floor it computes, and that is asserted directly.
  DateTime? lastNotBefore;
  DateTime? lastGoneAfter;

  @override
  PeerPresence peerPresenceInCurrentCall(
    matrix.Room room,
    String peerId, {
    DateTime? notBefore,
    DateTime? goneAfter,
  }) {
    lastNotBefore = notBefore;
    lastGoneAfter = goneAfter;
    return peerPresenceOverride ??
        (peerMembershipPresent ? PeerPresence.live : PeerPresence.gone);
  }

  /// Whether the account already holds a call, for the start-entry read.
  bool busy = false;

  @override
  bool get isBusy => busy;

  final Trace trace;

  /// The SFU's roster, which is now the only source of presence. The knobs
  /// below write into it, so a test still describes the world in terms of
  /// "my devices" and "is the peer here".
  FakeRoster? roster;

  List<String> _devices = const [];
  bool _remote = false;

  /// Devices of THIS account in the call, this one included — the way a test
  /// naturally describes it. Our own id is dropped on the way in, because the
  /// SFU only ever lists other participants.
  List<String> get devicesInCall => _devices;
  set devicesInCall(List<String> value) {
    _devices = value;
    _syncRoster();
  }

  bool get remotePresent => _remote;
  set remotePresent(bool value) {
    _remote = value;
    _syncRoster();
  }

  void _syncRoster() {
    final r = roster;
    if (r == null) return;
    final me = client.deviceID;
    r.identities = {
      for (final device in _devices)
        if (device != me) '${client.userID}:$device',
      if (_remote) '@peer:server:PEERDEVICE',
    };
    // A real roster notifies the moment the SFU's list changes.
    r.recompute();
  }

  final _declines = StreamController<Event>.broadcast();
  String? ringedNotificationId;

  /// Held open to reproduce a hangup landing mid-step.
  Completer<void>? holdRing;
  Completer<void>? holdJoin;
  Completer<void>? holdAnnounce;

  /// Whether anything is still subscribed for declines. A subscription made
  /// after teardown has nothing left able to cancel it.
  bool get watchingForDeclines => _declines.hasListener;

  @override
  Future<String?> ring(
    matrix.Room room, {
    required String membershipEventId,
    required bool video,
  }) async {
    trace('ring');
    if (holdRing != null) await holdRing!.future;
    return ringedNotificationId ??= '\$notification';
  }

  @override
  Stream<Event> declinesIn(matrix.Room room) => _declines.stream;

  final _rings = StreamController<Event>.broadcast();

  @override
  Stream<Event> ringsIn(matrix.Room room) => _rings.stream;

  /// The other person calling us at the same moment we call them.
  ///
  /// A real notification, because only a live one counts: sync replays old
  /// events, and a call from an hour ago is not somebody calling now.
  Future<void> peerAlsoCalls({Duration age = Duration.zero}) async {
    final sentAt = DateTime.now().subtract(age);
    _rings.add(
      Event(
        type: PangeaEventTypes.callNotification,
        content: {
          'application': {
            'type': 'm.call',
            'notification_type': 'ring',
            'sender_ts': sentAt.millisecondsSinceEpoch,
            'lifetime': 30000,
          },
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': '\$theirmembership',
          },
        },
        eventId: '\$theirs',
        senderId: '@peer:server',
        originServerTs: sentAt,
        room: matrix.Room(id: '!r:server', client: client),
      ),
    );
    await pumpEventQueue();
  }

  @override
  String? declineTarget(Event event) =>
      (event.content['m.relates_to'] as Map?)?['event_id'] as String?;

  /// A decline from an earlier call, replayed out of the room's history the way
  /// sync replays one.
  Future<void> peerDeclinedLongAgo() async {
    _declines.add(
      Event(
        type: 'decline',
        content: const {
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': '\$someoldcall',
          },
        },
        eventId: '\$old',
        senderId: '@peer:server',
        originServerTs: DateTime.now().subtract(const Duration(hours: 1)),
        room: matrix.Room(id: '!r:server', client: client),
      ),
    );
    await pumpEventQueue();
  }

  /// The other person turning down the call this device rang. [reason] is
  /// what a DEVICE says when it cannot take the call, as opposed to a person
  /// choosing not to.
  Future<void> peerDeclines({String? reason}) async {
    _declines.add(
      Event(
        type: 'decline',
        content: {
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': ringedNotificationId ?? '\$notification',
          },
          CallService.declineReasonField: ?reason,
        },
        eventId: '\$d',
        senderId: '@peer:server',
        originServerTs: DateTime.now(),
        room: matrix.Room(id: '!r:server', client: client),
      ),
    );
    await pumpEventQueue();
  }

  /// Publishes a new participant list, the way a join or leave would.
  Future<void> participantsBecome(List<String> ids) async {
    devicesInCall = ids;
    await pumpEventQueue();
  }

  Object? joinError;

  /// Modelled because it is the thing under test: the service holds a claim on
  /// this account's one call from before the join returns until it is given
  /// back, and a double that ignored it could not show it being released.
  bool joinClaimed = false;

  @override
  void abandonJoin(int attempt) => joinClaimed = false;
  Object? announceError;
  Object? retractError;
  bool retractFails = false;

  FakeCalls(super.client, this.trace);

  @override
  @override
  int get joinAttempt => 0;

  /// The grant a successful join hands back. Settable so a test can supply a
  /// token whose claims say something, which is what the roster is told.
  CallToken grant = const CallToken(jwt: 'jwt', url: 'ws://sfu');

  @override
  Future<CallToken> join(matrix.Room room) async {
    trace('join');
    // Claimed before the first await, as the real one does: the claim exists
    // precisely to cover the window this hold stands in for.
    joinClaimed = true;
    if (holdJoin != null) await holdJoin!.future;
    if (joinError != null) throw joinError!;
    return grant;
  }

  /// The membership this account holds, as the room would report it. Overridden
  /// because the real one reaches into the SDK, which a unit test has no
  /// business standing up.
  bool _retracted = false;

  /// What the ROOM reports, which is not the same as what announcing returned:
  /// the wait for the echo is deliberately short, so it can time out while the
  /// membership is perfectly well there a moment later.
  String? roomMembershipId = '\$membership';

  @override
  String? membershipEventIdIn(int? attempt) =>
      _retracted ? null : roomMembershipId;

  @override
  Future<String?> announce() async {
    trace('announce');
    if (holdAnnounce != null) await holdAnnounce!.future;
    if (announceError != null) throw announceError!;
    return membershipId;
  }

  String? membershipId = '\$membership';

  @override
  Future<bool> retract() async {
    trace('retract');
    _retracted = true;
    if (retractError != null) throw retractError!;
    return !retractFails;
  }
}

class FakeMedia extends CallMedia {
  final Trace trace;
  Object? connectError;
  bool hasTrack;
  Object? disposeError;

  FakeMedia(this.trace, {this.hasTrack = true});

  /// Held open to reproduce a hangup landing mid-connect.
  Future<void>? beforeConnect;

  /// Whether this double announces the live microphone the way the real object
  /// does -- from INSIDE connect, with the camera and the rest of coming up
  /// still to come. Turned off, it stands in for a connect that returned
  /// without ever reaching that announcement, which is how a test tells the
  /// grant apart from connect merely finishing.
  bool announcesMicrophone = true;

  @override
  Future<void> connect(CallToken grant, {required bool video}) async {
    if (beforeConnect != null) await beforeConnect;
    trace('connect(video: $video)');
    if (connectError != null) throw connectError!;
    // Untraced deliberately: this is a moment inside connect, not a step of
    // it, and what listens is timed against the call's own steps.
    if (announcesMicrophone) onMicrophoneLive?.call();
  }

  final _track = FakeTrack();

  /// Supplied by the test rather than built from a live connection.
  FakeRoster? fakeRoster;

  /// What the call told the roster about the token it dialled with.
  MetadataGrant? rosterGrant;

  @override
  CallRoster roster({
    required String myUserId,
    MetadataGrant metadataGrant = MetadataGrant.unknown,
  }) {
    rosterGrant = metadataGrant;
    return fakeRoster!;
  }

  @override
  AudioTrack? get publishedAudio => hasTrack ? _track : null;

  @override
  Future<void> dispose() async {
    trace('media.dispose');
    if (disposeError != null) throw disposeError!;
  }
}

class FakeCapture extends CallCaptureService {
  final Trace trace;
  Object? stopError;
  Object? startError;
  Completer<void>? holdStop;
  Completer<void>? holdStart;
  FakeCapture(this.trace) : super(sink: _NullSink());

  /// Modelled, not assumed. The recorder reads this back after starting to
  /// learn whether a tap actually attached, so a double that ignored it would
  /// hide exactly the case that reading it exists to catch.
  bool _recording = false;

  /// A device with no point to record from: starting succeeds, and nothing is
  /// recording afterwards.
  bool attachesNothing = false;

  /// Run immediately after the first frame of a run, inside the window between
  /// it and the next election.
  void Function()? afterFirstFrame;

  /// Whether this device has anywhere to record THROUGH. Modelled rather than
  /// inherited, because it is what the election reads and a double that always
  /// answered true could not stand up the case the ranking exists for.
  ///
  /// [start] is overridden too, so the real answer could never move here
  /// whatever this returned. What actually produces it -- a platform with no
  /// tap point, residue that survived a retry, taps that attached and died --
  /// is pinned in call_capture_test, under 'whether this device can record at
  /// all' and 'a device whose tap keeps dying'. These tests own the other half:
  /// what the election does once the answer is false.
  bool tapWorks = true;

  @override
  bool get canCapture => tapWorks;

  /// Every discard request, in order. A list rather than a flag: the request is
  /// level-triggered on every election, so what matters is the value at the
  /// moment the flush ran, not that one was ever made.
  final List<bool> discardRequests = [];

  @override
  void setDiscardOnStop(bool discard) {
    discardRequests.add(discard);
    super.setDiscardOnStop(discard);
  }

  @override
  bool get isRecording => _recording;

  /// Whether audio is actually reaching this recorder. Modelled as "recording
  /// and not pretending otherwise" because [start] here always delivers; the
  /// real gap between attaching a tap and a frame arriving is pinned in
  /// call_capture_test, under 'whether audio is actually reaching the recorder'.
  bool audioFlows = true;

  @override
  bool get capturingAudio => _recording && audioFlows && !_mutedHere;

  /// The run this fake is in. Bumped by [start] so a stop-restart pair reads as
  /// two runs, exactly as the real one does.
  int _run = 0;

  @override
  String? get captureRun => capturingAudio ? '$_run' : null;

  /// Modelled, because a mute really does end the run and start a new one when
  /// the learner speaks again -- and a double that ignored it could not show a
  /// sibling being told about the gap.
  bool _mutedHere = false;

  @override
  void setMuted(bool muted) {
    _mutedHere = muted;
    if (!muted) _run++;
    super.setMuted(muted);
  }

  @override
  Future<void> start(covariant Object track) async {
    trace('capture.start');
    if (holdStart != null) await holdStart!.future;
    if (startError != null) throw startError!;
    // A device with no working tap point attaches nothing and says so, exactly
    // as the real one does: start returns, and isRecording stays false.
    _recording = !attachesNothing && tapWorks;
    if (_recording) {
      _run++;
      // Modelled, because WHEN the first frame lands is load-bearing: the
      // ledger of what the siblings were doing is opened by it, and a double
      // that never delivered one would open the ledger at the next election
      // instead -- judging a sibling on a reading taken after it changed.
      onCaptureStarted?.call();
      // The window between that frame and the next election, which in a real
      // call is up to a whole presence tick. A test that wants to change what a
      // sibling is doing INSIDE it has nowhere else to stand.
      afterFirstFrame?.call();
    }
  }

  /// Whether each stop was asked to wait for deliveries, in order. A list, not
  /// a single value: finish() also stops without settling, so recording only
  /// the LAST one cannot tell teardown's choice from finish's.
  final List<bool> stopSettledDeliveries = [];

  /// Whether each stop was told to preserve this device's carrier status -- a
  /// peer-drop PAUSE (true) rather than a sibling handover (false). Parallel to
  /// [stopSettledDeliveries], and the only place a test can see that
  /// [ActiveCall] correctly told the recorder a peer-drop is not a handover.
  final List<bool> stopPreserveCarrier = [];

  /// The stop in flight, so a second caller JOINS the first rather than
  /// returning while it is still unwinding -- which is what the real service
  /// does (`_stopped ??= _stop()`). Without modelling that here, a fake stop
  /// that had already set `_recording = false` let a later caller straight
  /// through, and teardown looked finished while a flush was still running.
  Future<void>? _stopping;

  @override
  Future<void> stop({
    bool settleDeliveries = true,
    bool preserveCarrier = false,
  }) async {
    stopSettledDeliveries.add(settleDeliveries);
    stopPreserveCarrier.add(preserveCarrier);
    await (_stopping ??= _stop().whenComplete(() => _stopping = null));
  }

  Future<void> _stop() async {
    // Silent when there is nothing to stop, as the real one is. Tracing it
    // regardless made teardown look like it was stopping a recording that had
    // never started.
    if (!_recording) return;
    trace('capture.stop');
    _recording = false;
    if (holdStop != null) await holdStop!.future;
    if (stopError != null) throw stopError!;
  }

  @override
  Future<void> finish() async {
    // Without settling, as the real one does: finish is the caller that settles.
    await stop(settleDeliveries: false);
    trace('capture.finish');
  }

  /// The tap died and this recorder said so, which is what the real one does:
  /// it stops itself first and reports afterwards, so whoever hears it queues
  /// its restart behind a stop that is already in flight.
  void loseTap() {
    unawaited(stop());
    onCaptureLost?.call();
  }

  /// The tap died and the recorder has concluded it will not attach another
  /// one during this call -- which is what the real one does once the deaths
  /// reach its limit, and the only honest producer of "this device cannot
  /// record" the election has.
  void loseTapForGood() {
    tapWorks = false;
    loseTap();
  }

  /// The recording is gone and NOBODY was told — the callback was never wired,
  /// or was lost in a refactor. What is left is a recorder that answers
  /// isRecording false while its owner still believes it is recording.
  void loseTapUnannounced() => _recording = false;
}

/// A believable SFU join stamp for the tests that are not about join times.
final fakeJoinTime = DateTime.utc(2026, 8, 29, 12);

/// The SFU's participant list, without an SFU.
///
/// Overrides only the two reads that need a live connection, so everything the
/// real roster decides — who is a peer, who is a sibling device, and the freeze
/// while disconnected — is the code under test rather than a stub.
class FakeRoster extends CallRoster {
  FakeRoster({required super.room, required super.myUserId, this.trace});

  /// Shared with the recorder, so a test can assert the ORDER of a write
  /// against the stop it is supposed to precede. Microtask counting cannot say
  /// that; a single ordered list can.
  final Trace? trace;

  /// OFF by default. Most tests in this file assert on the trace by exact
  /// equality, and a double that volunteered extra steps into it would rewrite
  /// what every one of them is checking.
  bool traceWrites = false;

  Set<String> identities = {};
  bool connected = true;
  bool disposed = false;

  /// Modelled because the two ways of not being connected mean opposite things:
  /// while the connection is coming back the roster holds its last picture, and
  /// once it has gone for good it clears. A double with only one of them turned
  /// a reconnect into everybody hanging up.
  bool recovering = false;

  /// identity -> the join stamp the SFU reports, and whether it has described
  /// that participant at all.
  Map<String, (bool, DateTime)> joins = {};

  /// identity -> published attributes, which is how a sibling says whether it
  /// can record.
  Map<String, Map<String, String>> attributes = {};

  /// This device's own membership, once the SFU has given us one.
  (bool, DateTime)? myJoin;

  /// The identity the SFU names THIS device by, when a test cares which string
  /// that is. The real one is minted by the token service and is never the bare
  /// user id.
  String? myMemberIdentity;

  @override
  RosterRead get read => RosterRead(
    remotes: [
      for (final id in identities)
        RosterMember(
          identity: id,
          described: joins[id]?.$1 ?? true,
          joinedAt: joins[id]?.$2 ?? fakeJoinTime,
          attributes: attributes[id] ?? const {},
        ),
    ],
    me: myJoin == null
        ? null
        : RosterMember(
            identity: myMemberIdentity ?? myUserId,
            described: myJoin!.$1,
            joinedAt: myJoin!.$2,
          ),
  );

  /// What this device told its siblings about its CAPABILITY, in order.
  ///
  /// Only writes that carry the capability key are recorded. Two facts now
  /// travel in one write, and a list that read every write as a capability
  /// announcement would report one every time this device said something about
  /// what it was doing instead.
  final List<bool> announced = [];

  /// And what it told them it was actually DOING, in order. Null means it said
  /// it was not recording; a string is the run it named.
  final List<String?> announcedCapturing = [];

  /// Every write exactly as it went out. A list of MAPS, because what matters
  /// for the retraction is not only that it was published but that it was not
  /// queued behind another round trip.
  final List<Map<String, String>> publishedMaps = [];

  /// Held open by a test to keep an announcement in flight, which is the state
  /// in which the live answer and the landed one differ.
  Completer<void>? holdAnnounce;

  @override
  Future<bool> publishAttributes(Map<String, String> attributes) async {
    publishedMaps.add(Map.of(attributes));
    final capturingWritten = attributes[CallRoster.capturingAttribute];
    if (traceWrites && capturingWritten != null) {
      trace?.call(
        CaptureReport.of('me', capturingWritten).run == null
            ? 'publish(not recording)'
            : 'publish(recording)',
      );
    }
    final capability = attributes[CallRoster.canCaptureAttribute];
    if (capability != null) announced.add(capability != 'no');
    final capturing = attributes[CallRoster.capturingAttribute];
    if (capturing != null) {
      announcedCapturing.add(CaptureReport.of('me', capturing).run);
    }
    if (holdAnnounce != null) await holdAnnounce!.future;
    // A COMPLETED TURN, not a completed microtask. `setAttributes` is a signal
    // round trip that waits up to five seconds for the SFU; a double that
    // returned without ever yielding to the event loop would make a second
    // write look nearly free, and hide the whole cost of queueing one behind
    // another.
    await Future<void>.delayed(Duration.zero);
    return true;
  }

  @override
  bool get roomConnected => connected;

  @override
  bool get roomRecovering => !connected && recovering;

  @override
  void recompute() {
    // A disposed roster is detached from its room and notifies nobody. Pinning
    // it here means a teardown that forgot to dispose shows up as a test that
    // keeps receiving presence after the call ended.
    if (disposed) return;
    super.recompute();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// The Android foreground service, without Android.
class FakeForeground extends CallForegroundControl {
  final Trace trace;
  bool startReturns;

  /// Thrown by [start] when set, after the attempt is traced.
  Object? startThrows;

  /// Held open so a test can hang up WHILE the platform is still answering.
  Completer<void>? holdStart;
  FakeForeground(this.trace, {this.startReturns = true});

  /// The generation handed out by the last start, so the fake can check that
  /// later instructions carry the SAME one back -- an instruction stamped
  /// with another call's claim is exactly the bug the generation exists for.
  int lastGeneration = 0;

  /// The text the platform would render, recorded so a call that passed
  /// English on a Hindi phone is a test failure rather than something only a
  /// screenshot would catch.
  String lastMuteLabel = '';
  String lastChannelName = '';

  @override
  Future<int> start({
    required String peer,
    required bool video,
    required String muteLabel,
    required String channelName,
  }) async {
    trace('fgs.start(video: $video)');
    lastMuteLabel = muteLabel;
    lastChannelName = channelName;
    final hold = holdStart;
    if (hold != null) await hold.future;
    // How Android 12+ refuses a start from the background: not a quiet zero
    // but an exception out of startForegroundService itself, which reaches
    // Dart as a PlatformException.
    final throws = startThrows;
    if (throws != null) throw throws;
    if (!startReturns) return 0;
    return lastGeneration = lastGeneration + 1;
  }

  int _epoch = 0;

  @override
  Future<void> stop({required int generation}) async =>
      trace('fgs.stop(gen: $generation)');

  @override
  Future<void> setCamera(bool on, {required int generation}) async =>
      trace('fgs.camera($on, gen: $generation)');

  @override
  int onAction(void Function(String action) handle) => ++_epoch;

  @override
  void clearActionHandler(int epoch) {}
}

/// Only [addAudioRenderer] is ever reached, and the recorder is faked here, so
/// nothing on this needs a real implementation.
class FakeTrack implements AudioTrack {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _NullSink implements CallAudioSink {
  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}
  @override
  void discarded(PcmChunk chunk) {}

  @override
  Future<bool> close() async => true;
}

/// A logged-in client that can be made to forget its device id mid-call.
///
/// The SDK clears the id on logout and offers no way to set one, and a call
/// cannot start without one at all -- so the only window in which an election
/// can see a null is a logout landing while a call is already up. This is the
/// one way to stand a test in that window.
class ForgetfulClient extends Client {
  ForgetfulClient(
    super.clientName, {
    super.httpClient,
    required super.database,
  });

  /// Set to reproduce the logout, from the moment it is set onward.
  bool forgotDevice = false;

  @override
  String? get deviceID => forgotDevice ? null : super.deviceID;
}

/// The arbiter's rule-5 verdict for a device that claimed and outlasted its
/// bounded wait: unheld, carrying on, claim standing -- whatever the roster
/// shows. See `buildElection`.
class ResumedAsChosenOwnership extends CallOwnership {
  @override
  OwnershipDecision update({
    required Set<String> presentSiblingIds,
    required Set<String> silentSiblingIds,
    required bool siblingClaimObserved,
    required DateTime now,
  }) => const OwnershipDecision(
    resume: true,
    announceChosen: true,
    carriedOn: true,
  );
}

/// Registers the per-test setup every active-call test file needs. Call it
/// first in `main`.
void setUpActiveCallTests() {
  setUpAll(sqfliteFfiInit);
  setUp(() => trace = Trace());
}

late Trace trace;

/// Logged in, because the recording election ranks this device against its
/// siblings by device id and a client that never logged in has none.
Future<ForgetfulClient> bareClient() async {
  final client = ForgetfulClient(
    'active-call-test',
    httpClient: FakeMatrixApi(),
    database: await MatrixSdkDatabase.init(
      'active-call-test',
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    ),
  );
  await client.login(
    LoginType.mLoginPassword,
    token: 'abcd',
    identifier: AuthenticationUserIdentifier(
      user: '@test:fakeServer.notExisting',
    ),
    deviceId: 'GHTYAJCE',
  );
  return client;
}

Future<(ActiveCall, FakeCalls, FakeMedia, FakeCapture)> build({
  bool hasTrack = true,
  CallOwnership? ownership,
  Duration? answeredRingLifetime,
}) async {
  final calls = FakeCalls(await bareClient(), trace);
  final media = FakeMedia(trace, hasTrack: hasTrack);
  final capture = FakeCapture(trace);
  final roster = FakeRoster(
    room: media.room,
    myUserId: calls.client.userID ?? '',
    trace: trace,
  );
  media.fakeRoster = roster;
  calls.roster = roster;
  return (
    ActiveCall(
      calls: calls,
      media: media,
      capture: capture,
      ownership: ownership,
      answeredRingLifetime: answeredRingLifetime,
    ),
    calls,
    media,
    capture,
  );
}

/// A device that is NOT held while its siblings are in the call: the state
/// the real arbiter reaches when this device claimed and its bounded wait
/// ran out with a sibling still listed (rule 5; pinned in
/// call_ownership_test "a claimed device unmutes at the bounded wait
/// regardless"). Since client#9173 a HELD device is frozen out of the
/// election, so this is the state in which the recorder election among
/// siblings -- who records, who hands over, whose tail is discarded -- still
/// decides anything, and the tests of that election run in it.
Future<(ActiveCall, FakeCalls, FakeMedia, FakeCapture)> buildElection({
  bool hasTrack = true,
}) => build(hasTrack: hasTrack, ownership: ResumedAsChosenOwnership());

matrix.Room roomStub(Client c) => matrix.Room(id: '!r:server', client: c);
