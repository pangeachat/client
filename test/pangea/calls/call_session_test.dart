import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart' as matrix;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_call_time.dart';
import 'package:fluffychat/l10n/l10n_en.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_key_clock.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_ownership.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/calls/call_roster.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_sink.dart';
import 'package:fluffychat/routes/chat/calls/call_upload_gate.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/calls/ring_player.dart';
import 'package:fluffychat/routes/chat/calls/transcript_segments.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';

import 'package:pangea_call_capture/pangea_call_capture.dart'
    show CallForegroundControl;

/// A ring sound that records what it was asked to do, so a test can assert the
/// caller's ringback (#8807) starts while placing and stops on answer or end.
class _FakeSound implements RingSound {
  final List<String> log = [];
  @override
  Future<void> start(String asset) async => log.add('start:$asset');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> busy() async => log.add('busy');
  @override
  Future<void> playOnce(String asset) async => log.add('once:$asset');
  @override
  Future<void> dispose() async => log.add('dispose');
}

/// The narrowest fakes a session needs: a service whose join answers, media
/// that never touches the network, capture that records nothing.
class _FakeCalls extends CallService {
  _FakeCalls(super.client);

  /// When this device's original membership was written, for a rejoin.
  DateTime? membershipWrittenAtValue;

  @override
  DateTime? membershipWrittenAt(matrix.Room room, String eventId) =>
      membershipWrittenAtValue;

  bool retracted = false;

  /// Their ring, for the case where both sides call at once.
  final _rings = StreamController<matrix.Event>.broadcast();

  @override
  Stream<matrix.Event> ringsIn(matrix.Room room) => _rings.stream;

  /// The peer calling us at the same moment we call them.
  Future<void> peerAlsoCalls(matrix.Room room) async {
    _rings.add(
      matrix.Event(
        type: PangeaEventTypes.callNotification,
        content: {
          'application': {
            'type': 'm.call',
            'notification_type': 'ring',
            'sender_ts': DateTime.now().millisecondsSinceEpoch,
            'lifetime': 30000,
          },
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': r'$their-membership',
          },
        },
        eventId: r'$their-ring',
        senderId: '@friend:fakeServer.notExisting',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    await pumpEventQueue();
  }

  @override
  int get joinAttempt => 0;

  @override
  Future<CallToken> join(matrix.Room room) async =>
      const CallToken(jwt: 'jwt', url: 'ws://sfu');

  @override
  Future<String?> announce() async => '\$membership';

  @override
  String? membershipEventIdIn(int? attempt) => '\$membership';

  @override
  Future<bool> retract() async {
    retracted = true;
    return true;
  }

  @override
  Future<String?> ring(
    matrix.Room room, {
    required String membershipEventId,
    required bool video,
  }) async => '\$notification';

  @override
  Stream<matrix.Event> declinesIn(matrix.Room room) => const Stream.empty();

  @override
  String? declineTarget(matrix.Event event) => null;

  @override
  PeerPresence callerPresence(
    matrix.Room room,
    String callerId, {
    String? deviceId,
  }) => PeerPresence.live;

  @override
  PeerPresence ringCallPresence(
    matrix.Room room,
    IncomingCallNotification ring,
  ) => PeerPresence.live;

  @override
  void abandonJoin(int attempt) {}
}

/// A membership echo that never arrives -- not late, not ever. `announce()`
/// times out the way a slow sync or a homeserver hiccup does, and state never
/// catches up either, so the late-anchor retry ActiveCall runs in the
/// background exhausts its bounded attempts with nothing to show for them.
/// The ring this device was placing is never sent: no push goes out, and the
/// other side's phone never rings.
class _NeverEchoesCalls extends _FakeCalls {
  _NeverEchoesCalls(super.client);

  @override
  Future<String?> announce() async => null;

  @override
  String? membershipEventIdIn(int? attempt) => null;
}

/// A call that cannot be got into at all: the SFU refuses the join, so the
/// session fails before it ever reaches the call and learns nothing about who
/// was or was not there.
class _UnjoinableCalls extends _FakeCalls {
  _UnjoinableCalls(super.client);

  @override
  Future<CallToken> join(matrix.Room room) async =>
      throw StateError('the SFU refused this join');
}

/// The ordinary fake service; liveness is read by the REAL code from the
/// room state a joiner test writes (see `liveDevices`).
class _JoinerCalls extends _FakeCalls {
  _JoinerCalls(super.client);
}

class _FakeRoster extends CallRoster {
  _FakeRoster({required super.room, required super.myUserId});

  Set<String> identities = {};

  /// identity -> published attributes, so a test can make one of this account's
  /// other devices publish a pangea_chosen claim.
  Map<String, Map<String, String>> attributes = {};
  bool connected = true;

  @override
  RosterRead get read => RosterRead(
    remotes: [
      for (final id in identities)
        RosterMember(
          identity: id,
          described: true,
          joinedAt: DateTime.utc(2026, 8, 29, 12),
          attributes: attributes[id] ?? const {},
        ),
    ],
  );

  @override
  bool get roomConnected => connected;
}

/// Notes what the audio recorder held at the moment the record began to
/// finish -- the record makes the recording durable first thing.
class _LinkSpyRecord extends _SpyRecord {
  ({String? continuedFrom, String? handedOverTo})? Function()? linksNow;
  final linksAtFinish = <({String? continuedFrom, String? handedOverTo})?>[];

  @override
  Future<void> finish({
    required Duration duration,
    required bool video,
    bool captureRefused = false,
    bool answered = true,
    bool declined = false,
    bool writeTimelineEvent = true,
    bool mattered = true,
    String? anchorEventId,
    String? callerId,
    String? callKey,
  }) async {
    linksAtFinish.add(linksNow?.call());
  }
}

/// Records what the session asked the timeline for. Nothing in the suite
/// checked that a finished call writes its card at all -- the record's own
/// tests cover HOW a card is written, not WHETHER the session writes one --
/// and a browser run found a completed call that left no trace.
class _SpyRecord extends CallRecord {
  _SpyRecord()
    : super(
        roomId: '!r:server',
        transcripts: CallTranscriptSink(
          transcribe: (_) async => SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
        ),
        sendEvent: (content, txid) async => '\$sent',
        analytics: (eventId, uses, language) async {},
      );

  final cards = <({bool answered, bool declined, bool write, bool video})>[];

  @override
  Future<void> writeCard({
    required Duration duration,
    required bool video,
    required bool answered,
    required bool declined,
    required bool writeTimelineEvent,
    String? anchorEventId,
    String? callerId,
    String? callKey,
  }) async {
    cards.add((
      answered: answered,
      declined: declined,
      write: writeTimelineEvent,
      video: video,
    ));
  }
}

/// Someone turning the placed call down.
class _DecliningCalls extends _FakeCalls {
  _DecliningCalls(super.client);

  final _declines = StreamController<matrix.Event>.broadcast();

  void peerDeclines({String? reason}) => _declines.add(
    matrix.Event(
      type: PangeaEventTypes.callDecline,
      content: {CallService.declineReasonField: ?reason},
      senderId: '@friend:fakeServer.notExisting',
      eventId: r'$decline',
      originServerTs: DateTime.now(),
      room: matrix.Room(id: '!r:server', client: client),
    ),
  );

  @override
  Stream<matrix.Event> declinesIn(matrix.Room room) => _declines.stream;

  @override
  String? declineTarget(matrix.Event event) => r'$notification';
}

class _FakeMedia extends CallMedia {
  /// A device clock the test states, so a latched anchor is exact.
  _FakeMedia({super.now});

  _FakeRoster? fakeRoster;

  /// A camera that refuses to open, as a blocked web host or a denied prompt
  /// produces: the call still comes up, on audio.
  bool refuseCamera = false;

  /// Nothing to publish through at all: the call comes up and the other side
  /// hears silence.
  bool refuseCapture = false;

  @override
  bool get captureRefused => refuseCapture;

  @override
  bool get cameraFailed => refuseCamera;

  @override
  Future<void> connect(CallToken grant, {required bool video}) async {}

  @override
  lk.AudioTrack? get publishedAudio => null;

  @override
  CallRoster roster({
    required String myUserId,
    MetadataGrant metadataGrant = MetadataGrant.unknown,
  }) => fakeRoster ??= _FakeRoster(room: room, myUserId: myUserId);

  /// Whether a camera toggle actually ends up publishing. False is the shape
  /// the real media returns for a toggle it refused -- a call already released,
  /// or no participant to publish through -- which returns just as quietly as a
  /// toggle that worked.
  bool cameraTakes = true;

  /// Whether turning the microphone ON ends up publishing. False is the shape
  /// the real media returns for an unmute it refused -- a call already
  /// released, or no participant to publish through -- which comes back just as
  /// quietly as one that worked.
  bool micTakes = true;

  /// What turning the microphone OFF answers, which is whether there was a
  /// publication to stop at all. False is a mute that found nothing left to
  /// mute -- a call whose room has already gone -- which the media documents as
  /// a no-op rather than a failure.
  bool muteFindsAPublication = true;

  @override
  Future<bool> setMicrophoneEnabled(bool on) async =>
      on ? micTakes : muteFindsAPublication;

  /// Whether the camera was ever asked to OPEN (a restore/republish). The
  /// ownership hold must never reopen it on a device that is leaving.
  bool cameraOpened = false;

  @override
  Future<bool> setCameraEnabled(bool on) async {
    if (on) cameraOpened = true;
    return on && cameraTakes;
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> dispose() async {}
}

/// A room that records what the session puts in the timeline, so a test can
/// see the call card land without waiting on anything behind it.
class _RecordingRoom extends matrix.Room {
  _RecordingRoom({required super.id, required super.client});

  final List<Map<String, dynamic>> sent = [];
  final List<String> sentTypes = [];

  /// The transaction id each event was sent under, positionally beside [sent].
  ///
  /// Recorded because the id is what stops the server collapsing two events
  /// into one, and nothing else in this suite can see it: a transcript half
  /// whose id is not scoped to the writing device is a half the homeserver may
  /// treat as a resend of the learner's OTHER device's.
  final List<String?> sentTxids = [];

  /// Only the call CARDS.
  ///
  /// A session writes more than one kind of event -- the card the conversation
  /// shows, and this device's transcript half. Assertions about what the
  /// conversation shows must say so, or adding any second event type breaks
  /// them for reasons that have nothing to do with what they are testing.
  List<Map<String, dynamic>> get cards => [
    for (var i = 0; i < sent.length; i++)
      if (sentTypes[i] == PangeaEventTypes.call) sent[i],
  ];

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = matrix.EventTypes.Message,
    String? txid,
    matrix.Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    sent.add(content);
    sentTypes.add(type);
    sentTxids.add(txid);
    return '\$card';
  }
}

/// A room whose FIRST transcript send fails, exactly as a lost response does.
///
/// The half reached the server and was stored; only the reply went missing. The
/// device cannot tell that apart from a send that never landed, which is the
/// whole reason the transaction id has to be stable: the retry is the only
/// thing that can collapse the two.
class _FlakyTranscriptRoom extends _RecordingRoom {
  _FlakyTranscriptRoom({required super.id, required super.client});

  var _failedOnce = false;

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = matrix.EventTypes.Message,
    String? txid,
    matrix.Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    // Recorded before throwing: what the FIRST attempt sent under is half of
    // what this test is about.
    if (type == CallTranscriptContent.relType && !_failedOnce) {
      _failedOnce = true;
      sent.add(content);
      sentTypes.add(type);
      sentTxids.add(txid);
      throw Exception('the response never came back');
    }
    return super.sendEvent(
      content,
      type: type,
      txid: txid,
      inReplyTo: inReplyTo,
      editEventId: editEventId,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
      displayPendingEvent: displayPendingEvent,
    );
  }
}

/// A client that has lost its login by the time the retry runs.
///
/// Not contrived. The transcript is published after the last chunk has drained,
/// which is seconds to minutes after the call ended, and a logout, a soft
/// logout, or an access token the server stopped honouring all leave
/// `deviceID` and `userID` null on the live client.
class _ForgetfulClient extends matrix.Client {
  _ForgetfulClient(
    super.clientName, {
    required super.database,
    super.httpClient,
  });

  /// Set between two attempts at ONE publish.
  bool forgotten = false;

  @override
  String? get deviceID => forgotten ? null : super.deviceID;

  @override
  String? get userID => forgotten ? null : super.userID;
}

/// Records the recorder gate, which is the half of a mute the screen never
/// shows. On Android the tap runs upstream of LiveKit's publish mute, so this
/// gate is the only thing that stops a muted learner being recorded.
class _GateSpyCapture extends CallCaptureService {
  _GateSpyCapture() : super(sink: _NullSink());

  final List<bool> gate = [];

  @override
  void setMuted(bool muted) {
    gate.add(muted);
    super.setMuted(muted);
  }
}

/// Capture whose drain never finishes -- the shape of a call whose last chunks
/// are still in speech-to-text when the learner hangs up.
class _HangingCapture extends CallCaptureService {
  _HangingCapture() : super(sink: _NullSink());

  @override
  Future<void> finish() => Completer<void>().future;
}

/// Records what the app hands the platform to render.
class _LabelSpyForeground extends CallForegroundControl {
  const _LabelSpyForeground(this.seen);

  final List<({String mute, String channel})> seen;

  @override
  Future<int> start({
    required String peer,
    required bool video,
    required String muteLabel,
    required String channelName,
  }) async {
    seen.add((mute: muteLabel, channel: channelName));
    return 1;
  }

  @override
  Future<void> stop({required int generation}) async {}

  @override
  Future<void> setCamera(bool on, {required int generation}) async {}
}

/// A service the platform refuses until [accept] says otherwise, counting
/// every attempt the call makes.
class _RefusingForeground extends CallForegroundControl {
  bool accept = false;
  int starts = 0;
  int _generation = 0;

  @override
  Future<int> start({
    required String peer,
    required bool video,
    required String muteLabel,
    required String channelName,
  }) async {
    starts++;
    return accept ? ++_generation : 0;
  }

  @override
  Future<void> stop({required int generation}) async {}

  @override
  Future<void> setCamera(bool on, {required int generation}) async {}

  @override
  int onAction(void Function(String action) handle) => 0;

  @override
  void clearActionHandler(int epoch) {}
}

class _NullSink implements CallAudioSink {
  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}

  @override
  void discarded(PcmChunk chunk) {}

  @override
  Future<bool> close() async => true;
}

Future<matrix.Client> _bareClient() async => _signIn(
  matrix.Client(
    'call-session-test',
    httpClient: matrix.FakeMatrixApi(),
    database: await _scratchDatabase(),
  ),
);

/// A signed-in client that can be made to forget which device it is.
Future<_ForgetfulClient> _forgetfulClient() async => _signIn(
  _ForgetfulClient(
    'call-session-test',
    httpClient: matrix.FakeMatrixApi(),
    database: await _scratchDatabase(),
  ),
);

Future<matrix.MatrixSdkDatabase> _scratchDatabase() async =>
    matrix.MatrixSdkDatabase.init(
      'call-session-test',
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    );

Future<T> _signIn<T extends matrix.Client>(T client) async {
  await client.login(
    matrix.LoginType.mLoginPassword,
    token: 'abcd',
    identifier: matrix.AuthenticationUserIdentifier(
      user: '@test:fakeServer.notExisting',
    ),
    deviceId: 'GHTYAJCE',
  );
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // audioplayers has no platform in a unit test. A caller-side ringback (#8807)
  // builds a real AudioPlayer whose constructor errors on the global (`init`)
  // and per-player (`create`) channels; stub both so a placing session does not
  // fail with an unhandled MissingPluginException surfacing into a later test.
  // The ringback tests inject a fake sound; this covers the many existing tests
  // that build the default player when placing a call.
  for (final channel in const [
    'xyz.luan/audioplayers.global',
    'xyz.luan/audioplayers',
  ]) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          MethodChannel(channel),
          (methodCall) async => null,
        );
  }

  // Every finished call asks the dosage flags, which read the app's stored
  // config overrides, so the box has to exist.
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('call_session');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    await GetStorage.init('env_override');
  });

  // The session builds a sink on the process-wide upload gate, and one test
  // here leaves a transcription that never answers. See call_record_test.
  setUp(CallUploadGate.resetShared);

  Future<(CallSession, _FakeCalls, List<CallSession>)> build() async {
    final client = await _bareClient();
    final calls = _FakeCalls(client);
    final released = <CallSession>[];
    final session = CallSession.start(
      room: matrix.Room(id: '!r:server', client: client),
      video: false,
      callService: calls,
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: released.add,
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
    await pumpEventQueue();
    return (session, calls, released);
  }

  test(
    'a live session actually WRITES a transcript half to the room',
    () async {
      // The feature is only real if something calls it. Everything underneath
      // was built and green while nothing in the app ever wrote a transcript:
      // CallRecord.publishTranscript was optional and no caller supplied it. A
      // suite that proves every part works and never checks the parts are
      // connected reads as a working feature and ships a dark one.
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      // A device thirty seconds ahead of the SFU, latched exactly as the real
      // media does when the join response arrives.
      final sfuJoin = DateTime.utc(2026, 8, 26, 9);
      final media =
          _FakeMedia(now: () => sfuJoin.add(const Duration(seconds: 30)))
            ..anchorClocksTo((
              secondsMs: sfuJoin.millisecondsSinceEpoch,
              ms: sfuJoin.millisecondsSinceEpoch,
            ));
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();

      final publish = session.transcriptPublisher;
      expect(
        publish,
        isNotNull,
        reason: 'the live call must supply a publisher, not leave it null',
      );

      await publish!(
        callKey: r'$anchor:server',
        segments: const [TranscriptSegment('hola que tal')],
        chunksCaptured: 1,
        chunksTranscribed: 1,
        chunksLost: 0,
        chunksRefusedUnsubscribed: 0,
        chunksSuppressed: 0,
        captureRefused: false,
        drainComplete: true,
        langCode: 'es',
      );

      final index = room.sentTypes.indexOf(CallTranscriptContent.relType);
      expect(
        index,
        isNonNegative,
        reason: 'the publisher must reach the room, not merely exist',
      );

      final written = room.sent[index];
      expect(written['call_key'], r'$anchor:server');
      expect(written['m.relates_to'], {
        'rel_type': CallTranscriptContent.relType,
        'event_id': r'$anchor:server',
      });
      expect((written['segments'] as List).single['text'], 'hola que tal');

      // And the join-time clock readings reach the event. This is the seam
      // between the media that latched them and the half that carries them,
      // and it is the one step the reader-side tests cannot see: without it
      // every published half is unanchored, the correction never applies, and
      // nothing else in the suite would notice.
      expect(
        CallTranscriptContent.fromJson(written)!.clockAnchor?.offsetMs,
        30000,
      );

      // And the WRITING DEVICE, on the same terms. This is the other seam only
      // a live session can prove: the sender is the account, and handing the
      // account where the device belongs is exactly the defect -- two of a
      // learner's devices then write two halves nothing can tell apart, and the
      // reader keeps one and presents it as the whole of what they said.
      expect(client.deviceID, isNotNull);
      expect(written['device_id'], client.deviceID);

      // Right down to the transaction id, which is what stops the homeserver
      // reading the second device's half as a resend of the first's.
      expect(
        room.sentTxids[index],
        CallTranscriptContent.txnId(
          r'$anchor:server',
          client.userID!,
          client.deviceID,
        ),
      );
    },
  );

  test('a retried half keeps the transaction id the first attempt used', () async {
    // The transaction id IS the idempotency key, and it is built from the
    // account and the device. `CallRecord` freezes everything else it sends
    // before the first attempt -- segments, every count, the language -- for
    // exactly the reason stated there: a resend only collapses server-side if
    // it is the same event. The identity was the one part still read off the
    // live client on every attempt.
    //
    // So: the first send reaches the server and is stored, its response is
    // lost, and the client drops its login before the retry. The retry then
    // went out under a DIFFERENT id with no device on it, the homeserver stored
    // it as a separate event, and the reader -- which now groups an account's
    // halves by device -- showed the learner two devices and merged the same
    // speech twice. That is the loss the per-device keying exists to prevent,
    // arriving through the retry path instead.
    final client = await _forgetfulClient();
    // The SDK's own background sync reads `userID` on every loop, and this
    // client is about to have none. Stopped so the test's output is the test's,
    // not a page of the SDK complaining about a state only this fixture
    // produces.
    client.backgroundSync = false;
    await client.abortSync();
    final room = _FlakyTranscriptRoom(id: '!r:server', client: client);
    final deviceWhileRecording = client.deviceID;
    final accountWhileRecording = client.userID;
    expect(deviceWhileRecording, isNotNull);

    final session = CallSession.start(
      room: room,
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
    await pumpEventQueue();

    // Between the two attempts, and nowhere else: the retry sleeps a second
    // before it runs, which is where a logout lands in the real failure.
    Future.delayed(const Duration(milliseconds: 200), () {
      client.forgotten = true;
    });

    await session.record.finish(
      duration: const Duration(seconds: 5),
      video: false,
      callKey: r'$anchor:server',
    );

    expect(
      client.forgotten,
      isTrue,
      reason: 'the identity must actually have gone, or this proves nothing',
    );

    final txids = [
      for (var i = 0; i < room.sentTypes.length; i++)
        if (room.sentTypes[i] == CallTranscriptContent.relType)
          room.sentTxids[i],
    ];
    expect(
      txids,
      hasLength(2),
      reason: 'one failed attempt and one that landed',
    );
    expect(
      txids.toSet(),
      {
        CallTranscriptContent.txnId(
          r'$anchor:server',
          accountWhileRecording!,
          deviceWhileRecording,
        ),
      },
      reason:
          'both attempts are one publish, so both carry the id the device that '
          'did the RECORDING gives it',
    );

    // And the half itself still names that device, so the reader groups the
    // retry with the recording rather than with an account-wide unknown.
    final halves = [
      for (var i = 0; i < room.sentTypes.length; i++)
        if (room.sentTypes[i] == CallTranscriptContent.relType) room.sent[i],
    ];
    expect(
      halves.map((half) => half['device_id']),
      everyElement(deviceWhileRecording),
    );
  });

  test('the call card is written at hangup, not after transcription', () async {
    // The card states the duration, who called and whether it was answered --
    // all of it known the instant the call ends. It used to be written in a
    // whenComplete on hangUp, which drains every captured chunk through
    // speech-to-text first: the card arrived 10-60s late, and was lost
    // entirely if the learner closed the tab before the last chunk came back.
    final client = await _bareClient();
    final room = _RecordingRoom(id: '!r:server', client: client);
    final neverTranscribes = Completer<SpeechToTextResponseModel>();
    final session = CallSession.start(
      room: room,
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) => neverTranscribes.future,
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      mediaOverride: _FakeMedia(),
      captureOverride: _HangingCapture(),
    );
    await pumpEventQueue();

    session.endCall();
    await pumpEventQueue();

    expect(
      room.cards.map((e) => e['type'] ?? 'pangea.call'),
      isNotEmpty,
      reason: 'the card must not wait for speech-to-text that may never return',
    );
    expect(neverTranscribes.isCompleted, isFalse, reason: 'still transcribing');
  });

  test('a session can be fullscreen from its first frame', () async {
    // A call answered on an account that is NOT the foregrounded one has no
    // chat pane to be shown in -- its room belongs to another account, so
    // navigating there lands on RoomUnavailablePanel. GlobalCallTile presents
    // it instead, and renders the full CallPanel only when the session is
    // fullscreen; otherwise it renders CallMiniTile, which has neither hangup
    // nor mute.
    //
    // So the flag has to travel with CONSTRUCTION. Toggling it after
    // `activeCall.value` is assigned would paint one frame of a call the
    // learner has just answered and cannot end, because that assignment is
    // what makes the tile build.
    final client = await _bareClient();
    final session = CallSession.start(
      room: matrix.Room(id: '!r:server', client: client),
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      fullscreen: true,
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
    await pumpEventQueue();

    expect(
      session.fullscreen,
      isTrue,
      reason: 'the first frame must already be the full panel',
    );

    // And the default is unchanged, so every existing caller -- placing a
    // call, answering on the active account, returning from a rejoin offer --
    // behaves exactly as before.
    final (ordinary, _, _) = await build();
    expect(ordinary.fullscreen, isFalse);
    session.endCall();
    ordinary.endCall();
  });

  test('showing a call fullscreen twice keeps it fullscreen', () async {
    // The floating tile is the only way back to a call whose room cannot be
    // navigated to -- one on an account that is not the foregrounded one --
    // and it hands that tap to this. A TOGGLE would turn fullscreen back off
    // on a double tap, or on two callbacks arriving before the tile rebuilds,
    // dropping the learner into CallMiniTile, which has neither hangup nor
    // mute: a live call with no way to end it.
    final (session, _, _) = await build();

    session.showFullscreen();
    expect(session.fullscreen, isTrue);
    session.showFullscreen();
    expect(session.fullscreen, isTrue, reason: 'showing is not toggling');

    // And it un-minimizes, because a minimized call is not being shown.
    session.minimize();
    expect(session.fullscreen, isFalse);
    session.showFullscreen();
    expect(session.minimized, isFalse);
    expect(session.fullscreen, isTrue);
    session.endCall();
  });

  test('minimize, expand and fullscreen notify without overflowing', () async {
    // A blanket edit once made the session's notify helper call itself, and
    // nothing noticed because nothing constructed a session. This is the
    // cheapest construction that exercises every UI-state notification.
    final (session, _, _) = await build();
    var notified = 0;
    session.addListener(() => notified++);

    session.minimize();
    expect(session.minimized, isTrue);
    session.expand();
    expect(session.minimized, isFalse);
    session.toggleFullscreen();
    expect(session.fullscreen, isTrue);
    session.minimize();
    expect(session.fullscreen, isFalse, reason: 'minimizing exits fullscreen');
    expect(notified, 4);

    session.attachPresenter();
    expect(session.hasPresenter, isTrue);
    session.detachPresenter();
    expect(session.hasPresenter, isFalse);
    expect(notified, 6);
    session.endCall();
  });

  test(
    'ending latches immediately and hands the session over exactly once',
    () async {
      final (session, _, released) = await build();
      session.endCall();
      expect(session.isOver, isTrue, reason: 'the outcome latch is immediate');
      // The HANDOVER is deliberately not synchronous. Release runs from inside
      // the call's own listener walk, and the holder disposes the call on
      // release -- disposing a notifier mid-notification corrupts its listener
      // bookkeeping (a RangeError deep in notifyListeners, seen live). So the
      // latch is instant, the handover is a microtask later.
      expect(released, isEmpty, reason: 'not from inside the notification');
      await pumpEventQueue();
      expect(released, [session]);
    },
  );

  test('a view detaching after disposal is absorbed, not a crash', () async {
    final (session, _, released) = await build();
    session.attachPresenter();
    session.endCall();
    await pumpEventQueue();
    expect(released, [session]);
    session.dispose();
    // The global tile and chat host detach on unmount, which happens AFTER the
    // holder disposed the session on the ordinary path of a call ending.
    session.detachPresenter();
  });
  test(
    'an activity call ends itself at the cap, with finish reason cap',
    () async {
      final client = await _bareClient();
      client.accountData['m.direct'] = matrix.BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:fakeServer.notExisting': ['!r:server'],
        },
      );
      final media = _FakeMedia();
      final session = CallSession.start(
        room: _RecordingRoom(id: '!r:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        activityRoomId: '!activity:server',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      final began = session.callStartedAt!;

      session.checkActivityCap(
        began.add(CallSession.activityCallCap - const Duration(seconds: 1)),
      );
      expect(session.isOver, isFalse);
      expect(session.finishReason, isNull);

      session.checkActivityCap(began.add(CallSession.activityCallCap));
      expect(session.isOver, isTrue);
      expect(session.finishReason, 'cap');
      await pumpEventQueue();
    },
  );

  test('ending the activity during its live call hangs up as Hang up does and '
      'stores no done intent', () async {
    final client = await _bareClient();
    client.accountData['m.direct'] = matrix.BasicEvent(
      type: 'm.direct',
      content: {
        '@friend:fakeServer.notExisting': ['!r:server'],
      },
    );
    final store = InMemoryActivityCallStore();
    final finisher = ActivityCallFinisher(
      client: client,
      store: store,
      ready: () async => true,
      sessionGone: (_) => false,
      seatFinished: (_) => false,
      send: (room, type, txn, content) async => r'$sent',
    )..start();
    addTearDown(finisher.dispose);
    final media = _FakeMedia();
    final session = CallSession.start(
      room: _RecordingRoom(id: '!r:server', client: client),
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      notificationEventId: r'$ring',
      callerMembershipEventId: r'$caller-membership',
      activityRoomId: '!activity:server',
      mediaOverride: media,
      captureOverride: CallCaptureService(sink: _NullSink()),
    );
    await pumpEventQueue();
    final roster = media.fakeRoster!;
    roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
    roster.recompute();
    await pumpEventQueue();
    expect(session.hadPeer, isTrue);
    expect(session.isOver, isFalse);

    final activity = matrix.Room(id: '!activity:server', client: client);
    await ActivityCallFinisher.requestDone(activity, liveCall: session);
    await pumpEventQueue();

    expect(session.isOver, isTrue);
    expect(session.endedByMe, isTrue);
    expect(session.finishReason, 'hangup');
    expect(await store.intents(), isEmpty);

    // With the call over, the same request is the stored intent again.
    await ActivityCallFinisher.requestDone(activity, liveCall: session);
    final intents = await store.intents();
    expect(intents.map((i) => i.reason), ['done']);
  });

  test('an activity call credits its words to the session; a direct-chat '
      'call to its own chat', () async {
    final client = await _bareClient();
    CallSession start({String? activityRoomId}) => CallSession.start(
      room: _RecordingRoom(id: '!r:server', client: client),
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      notificationEventId: r'$ring',
      callerMembershipEventId: r'$caller-membership',
      activityRoomId: activityRoomId,
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
    );

    final activity = start(activityRoomId: '!activity:server');
    expect(activity.record.roomId, '!r:server');
    expect(activity.record.creditRoomId, '!activity:server');
    activity.endCall();
    await pumpEventQueue();
    activity.dispose();
    await pumpEventQueue();

    final direct = start();
    expect(direct.record.creditRoomId, isNull);
    direct.endCall();
    await pumpEventQueue();
    direct.dispose();
    await pumpEventQueue();
  });

  test('a live call covers its home screen, so nothing from the timeline '
      'opens over it; a direct-chat call minimized no longer does', () async {
    final client = await _bareClient();
    client.accountData['m.direct'] = matrix.BasicEvent(
      type: 'm.direct',
      content: {
        '@friend:fakeServer.notExisting': ['!r:server'],
      },
    );
    Future<CallSession> live({String? activityRoomId}) async {
      final media = _FakeMedia();
      final session = CallSession.start(
        room: _RecordingRoom(id: '!r:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        activityRoomId: activityRoomId,
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      return session;
    }

    final activity = await live(activityRoomId: '!activity:server');
    bool covers(String room, CallSession? call, {bool docks = true}) =>
        callPanelCovers(room, call, docksUnderGoals: docks);
    expect(covers('!activity:server', activity), isTrue);
    // Its DM is not its home: the call shows on the activity only.
    expect(covers('!r:server', activity), isFalse);
    expect(covers('!activity:server', null), isFalse);
    // Minimized where its screen docks it, the chat is in view; where it
    // cannot dock, it is shown as its panel.
    activity.minimize();
    expect(covers('!activity:server', activity), isFalse);
    expect(covers('!activity:server', activity, docks: false), isTrue);
    activity.endCall();
    await pumpEventQueue();

    // Only a direct-chat call can be minimized (an activity call's panel has
    // no minimize): the slim tile leaves its chat in view.
    final direct = await live();
    expect(covers('!r:server', direct, docks: false), isTrue);
    direct.minimize();
    expect(covers('!r:server', direct, docks: false), isFalse);
    direct.expand();
    expect(covers('!r:server', direct, docks: false), isTrue);
    direct.endCall();
    await pumpEventQueue();
  });

  group('the survivor card', () {
    /// An ANSWERED call on the side that does not write: the ring names the
    /// caller's membership, the peer is present, and the writer -- the other
    /// side -- may or may not get its card out before dying.
    Future<(CallSession, _RecordingRoom, _FakeMedia)> answeredCall() async {
      final client = await _bareClient();
      // A DIRECT chat, so the peer resolves: the survivor names the caller.
      client.accountData['m.direct'] = matrix.BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:fakeServer.notExisting': ['!r:server'],
        },
      );
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      return (session, room, media);
    }

    // A caller whose app dies between ringing and being answered leaves a
    // membership that still reads as "calling", so a call back can look like
    // glare. If the tie-break then hands the writing to that dead device, the
    // attempt used to vanish from the conversation entirely: the survivor
    // check only ran for calls somebody had actually joined.
    test(
      'an attempt the other side was never alive to write is still written',
      () async {
        final client = await _bareClient();
        client.accountData['m.direct'] = matrix.BasicEvent(
          type: 'm.direct',
          content: {
            '@friend:fakeServer.notExisting': ['!r:server'],
          },
        );
        final room = _RecordingRoom(id: '!r:server', client: client);
        final calls = _FakeCalls(client);
        final session = CallSession.start(
          room: room,
          video: false,
          callService: calls,
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async {},
          onReleased: (_) {},
          mediaOverride: _FakeMedia(),
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        await pumpEventQueue();
        // Their ring lands while we are placing ours: glare, as far as we can
        // tell. Nobody ever joins.
        await calls.peerAlsoCalls(room);
        await pumpEventQueue();
        session.timelineEventsOverride = () async => const [];
        session.endCall();
        await pumpEventQueue();

        await session.survivorCheckNowForTest();
        expect(
          room.cards,
          hasLength(1),
          reason: 'a real attempt has to leave a trace even so',
        );
      },
    );

    test('the writer dying leaves the survivor to write the card', () async {
      final (session, room, _) = await answeredCall();
      session.timelineEventsOverride = () async => const [];
      session.endCall();
      await pumpEventQueue();
      expect(room.cards, isEmpty, reason: 'the answerer never fast-writes');

      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1), reason: 'the survivor card');
      final card = room.cards.single;
      expect(card[CallRecord.callKeyField], r'$caller-membership');
      expect(card['answered'], isTrue);
      expect(card['declined'], isFalse);
      expect(card['caller'], '@friend:fakeServer.notExisting');
    });

    test("the writer's card arriving means the survivor stays quiet", () async {
      final (session, room, _) = await answeredCall();
      final client = room.client;
      session.timelineEventsOverride = () async => [
        matrix.Event(
          type: PangeaEventTypes.call,
          content: {CallRecord.callKeyField: r'$caller-membership'},
          senderId: '@friend:fakeServer.notExisting',
          eventId: r'$their-card',
          originServerTs: DateTime.now(),
          room: matrix.Room(id: '!r:server', client: client),
        ),
      ];
      session.endCall();
      await pumpEventQueue();

      await session.survivorCheckNowForTest();

      expect(room.cards, isEmpty, reason: 'their card exists; nothing to add');
    });

    test("a stranger's card does not stop the survivor writing", () async {
      // The key is the caller's membership event id, which every room member
      // can see DURING the call. Checking only type and key let anyone post a
      // card carrying it inside the settle window: this check found it, the
      // real survivor card was never written, and the timeline then correctly
      // refused to draw the forgery -- leaving the call with no card from
      // anybody, and its transcript unreachable.
      final (session, room, _) = await answeredCall();
      final client = room.client;
      session.timelineEventsOverride = () async => [
        matrix.Event(
          type: PangeaEventTypes.call,
          content: {CallRecord.callKeyField: r'$caller-membership'},
          senderId: '@stranger:evil.example',
          eventId: r'$forged',
          originServerTs: DateTime.now(),
          room: matrix.Room(id: '!r:server', client: client),
        ),
      ];
      session.endCall();
      await pumpEventQueue();

      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1), reason: 'the real card is written');
    });

    test('a card whose send FAILED does not stop the survivor either', () async {
      // It is kept locally and marked errored, nothing retries it, and the
      // peer never receives it -- so treating it as already written suppresses
      // the one write that would have reached them.
      final (session, room, _) = await answeredCall();
      final client = room.client;
      session.timelineEventsOverride = () async => [
        matrix.Event(
          type: PangeaEventTypes.call,
          content: {CallRecord.callKeyField: r'$caller-membership'},
          senderId: '@friend:fakeServer.notExisting',
          eventId: r'$never-sent',
          originServerTs: DateTime.now(),
          room: matrix.Room(id: '!r:server', client: client),
          status: matrix.EventStatus.error,
        ),
      ];
      session.endCall();
      await pumpEventQueue();

      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1));
    });

    test("an unvouchable card does not stop the survivor writing", () async {
      // The other half of the same attack. This check decides whether to SKIP
      // writing the real card, so a card that cannot prove it came from a
      // party to the call must not be able to stop us -- otherwise a stranger
      // who was in the room during the call posts one carrying the key, the
      // survivor stays quiet, the timeline correctly refuses to draw the
      // forgery, and the call ends with no card from anybody.
      final (session, room, _) = await answeredCall();
      final client = room.client;
      client.accountData.remove('m.direct');
      session.timelineEventsOverride = () async => [
        matrix.Event(
          type: PangeaEventTypes.call,
          content: {CallRecord.callKeyField: r'$caller-membership'},
          senderId: '@third:server',
          eventId: r'$unvouchable',
          originServerTs: DateTime.now(),
          room: matrix.Room(id: '!r:server', client: client),
        ),
      ];
      session.endCall();
      await pumpEventQueue();

      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1), reason: 'the real card is written');
    });

    test('a refused microphone is declared, not read as silence', () async {
      // The state a phone lands in when the browser will not grant it a
      // microphone -- exactly what the local two-device test produces. The
      // sink sees no chunks, so the half looks identical to a muted
      // speaker's, and the screen then tells the learner that somebody who
      // talked the whole call "did not say anything": a confident claim about
      // a person, sourced entirely from our own failure.
      //
      // Driven through the real hangup rather than by calling finish()
      // directly. Passing the flag in by hand proves the parameter exists and
      // nothing about whether the session fills it in, which is the part that
      // was missing.
      final (session, room, media) = await answeredCall();
      media.refuseCapture = true;
      session.timelineEventsOverride = () async => const [];
      session.endCall();
      await pumpEventQueue();

      final index = room.sentTypes.indexOf(CallTranscriptContent.relType);
      expect(index, isNonNegative, reason: 'a half was written');
      expect(
        room.sent[index]['capture_refused'],
        isTrue,
        reason: 'and it says the microphone never opened',
      );
    });

    test('an ordinary call does not claim its microphone failed', () async {
      // The counterweight: the flag must not fire on every call, or it would
      // hedge every transcript and mean nothing.
      final (session, room, _) = await answeredCall();
      session.timelineEventsOverride = () async => const [];
      session.endCall();
      await pumpEventQueue();

      final index = room.sentTypes.indexOf(CallTranscriptContent.relType);
      expect(index, isNonNegative);
      expect(room.sent[index]['capture_refused'], isFalse);
    });

    test('the survivor never invents an answered call', () async {
      // A caller whose app dies mid-ring leaves a membership that still reads
      // as calling, so a call BACK looks like glare: peerAlsoPlaced turns on,
      // the tie-break hands the writing to the dead device, and this side
      // takes the survivor path -- for a call nobody ever joined. Writing
      // that as answered puts "Voice call" in the conversation for a ring
      // that was never picked up.
      final client = await _bareClient();
      client.accountData['m.direct'] = matrix.BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:fakeServer.notExisting': ['!r:server'],
        },
      );
      final room = _RecordingRoom(id: '!r:server', client: client);
      final calls = _FakeCalls(client);
      final session = CallSession.start(
        room: room,
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        // We PLACED this one: no ring came in, so there is nothing to answer.
        notificationEventId: null,
        callerMembershipEventId: null,
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      await calls.peerAlsoCalls(room);
      expect(
        session.hadPeer,
        isFalse,
        reason: 'nobody ever joined; the roster stayed empty',
      );

      session.timelineEventsOverride = () async => const [];
      session.endCall();
      await pumpEventQueue();
      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1), reason: 'the attempt is still recorded');
      expect(
        room.cards.single['answered'],
        isFalse,
        reason: 'nobody answered it, and the survivor may not pretend they did',
      );
    });

    /// A plain CALLEE: rung, holding the caller's membership as the call's
    /// key, with no glare anywhere near it.
    Future<(CallSession, _RecordingRoom)> rungCallee(CallService calls) async {
      final client = calls.client;
      client.accountData['m.direct'] = matrix.BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:fakeServer.notExisting': ['!r:server'],
        },
      );
      final room = _RecordingRoom(id: '!r:server', client: client);
      final session = CallSession.start(
        room: room,
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      session.timelineEventsOverride = () async => const [];
      return (session, room);
    }

    test('a caller who died leaves the CALLEE to write the card', () async {
      // No glare, nothing exotic: the caller rings, its app dies before the
      // hangup writes the card, and the callee answers into an empty call.
      // The callee is the only device left that knows this call happened --
      // it holds the ring and the key that came with it -- and it was
      // refused, because the entitlement to stand in was read off "did
      // somebody arrive" rather than "was somebody rung". A call that rang
      // this very device left the conversation with nothing.
      final client = await _bareClient();
      final (session, room) = await rungCallee(_FakeCalls(client));
      expect(
        session.hadPeer,
        isFalse,
        reason: 'the caller was already gone when we got in',
      );

      session.endCall();
      await pumpEventQueue();
      expect(room.cards, isEmpty, reason: 'the callee never fast-writes');

      await session.survivorCheckNowForTest();

      expect(room.cards, hasLength(1), reason: 'and the ring left no trace');
      final card = room.cards.single;
      expect(
        card['answered'],
        isFalse,
        reason: 'nobody was there, and this side may only say what it saw',
      );
      expect(card['declined'], isFalse, reason: 'nor invent a refusal');
      expect(card[CallRecord.callKeyField], r'$caller-membership');
      expect(
        card['caller'],
        '@friend:fakeServer.notExisting',
        reason: 'the card names who called, not who wrote it',
      );
    });

    test('a call that never got in writes nothing; it never looked', () async {
      // The other half of the same rule, and the reason a ring alone is not
      // enough. This session failed before it reached the call, so it knows
      // only that a ring arrived -- nothing whatever about the caller, who
      // may be alive and still ringing. "Nobody answered" from here is a
      // guess, and one that would land EARLIER than the truthful card the
      // caller writes if the learner simply taps answer again and talks.
      final client = await _bareClient();
      final (session, room) = await rungCallee(_UnjoinableCalls(client));
      expect(
        session.isFailed,
        isTrue,
        reason:
            'the call has to have actually failed for this to mean '
            'anything',
      );

      session.dismissFailed();
      await pumpEventQueue();
      await session.survivorCheckNowForTest();

      expect(room.cards, isEmpty);
    });
  });

  // The ongoing-call notification is drawn by Android, which has none of the
  // app's translations. Its mute button and its channel name therefore have
  // to be handed over, and a call that forgets shows a learner reading their
  // phone in Hindi an English button on every call.
  test('the platform is given the labels in the learner\'s language', () async {
    final client = await _bareClient();
    final seen = <({String mute, String channel})>[];
    CallSession.start(
      room: _RecordingRoom(id: '!r:server', client: client),
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      platformLabels: (mute: 'Mute-hi', channel: 'Channel-hi'),
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
      foregroundOverride: _LabelSpyForeground(seen),
    );
    await pumpEventQueue();

    expect(seen, isNotEmpty, reason: 'the service was never started');
    expect(seen.single.mute, 'Mute-hi');
    expect(seen.single.channel, 'Channel-hi');
  });

  // #410: the first call's service is refused while the microphone dialog is
  // up, and the app coming back to the foreground -- the dialog closing, or
  // the learner returning after leaving from it -- is when Android will let
  // it start. The call can only answer that moment if something tells it.
  test('coming back to the app asks again for a refused service', () async {
    final client = await _bareClient();
    final fgs = _RefusingForeground();
    final session = CallSession.start(
      room: _RecordingRoom(id: '!r:server', client: client),
      video: false,
      callService: _FakeCalls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      mediaOverride: _FakeMedia(),
      captureOverride: CallCaptureService(sink: _NullSink()),
      foregroundOverride: fgs,
    );
    await pumpEventQueue();
    expect(fgs.starts, 1, reason: 'the entry attempt, refused');

    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    fgs.accept = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(fgs.starts, 2, reason: 'the return to the app was never heard');

    session.dispose();
    await pumpEventQueue();
  });

  group('the ended-call summary', () {
    Future<(CallSession, List<CallSession>)> answeredThenEnded() async {
      final client = await _bareClient();
      final released = <CallSession>[];
      final media = _FakeMedia();
      final session = CallSession.start(
        room: _RecordingRoom(id: '!r:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: released.add,
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      session.endCall();
      await pumpEventQueue();
      return (session, released);
    }

    test(
      'an answered call holds a summary; the busy claim is already free',
      () async {
        final (session, released) = await answeredThenEnded();
        expect(session.showingSummary, isTrue);
        expect(
          session.isOver,
          isTrue,
          reason: 'a redial must be able to step over the held session',
        );
        expect(released, isEmpty, reason: 'the handover is what waits');
        expect(session.endedAt, isNotNull);
        session.dismissSummary();
        await pumpEventQueue();
        expect(released, hasLength(1));
      },
    );

    test('the summary dismisses itself after its lifetime', () async {
      final (session, released) = await answeredThenEnded();
      expect(session.showingSummary, isTrue);
      await Future<void>.delayed(
        CallSession.summaryLifetime + const Duration(milliseconds: 300),
      );
      await pumpEventQueue();
      expect(released, hasLength(1), reason: 'the 3s timer handed it over');
      expect(session.showingSummary, isFalse);
    });

    // The caller is owed the reason. The status line had it all along, but a
    // declined call released at once, so it was never on screen: a busy line
    // read as the plain "Call declined" card in the chat behind it.
    test('a declined call stays on screen long enough to say why', () async {
      final client = await _bareClient();
      final calls = _DecliningCalls(client);
      final released = <CallSession>[];
      final session = CallSession.start(
        room: _RecordingRoom(id: '!r:server', client: client),
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: released.add,
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      calls.peerDeclines(reason: CallService.declineBusy);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      await pumpEventQueue();
      expect(session.showingSummary, isTrue);
      expect(released, isEmpty);
      expect(callStatusLine(L10nEn(), session), contains('on another call'));
      session.dismissSummary();
      await pumpEventQueue();
      expect(released, hasLength(1));
    });

    test('a call nobody answered releases at once, as before', () async {
      final client = await _bareClient();
      final released = <CallSession>[];
      final session = CallSession.start(
        room: _RecordingRoom(id: '!r:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: released.add,
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      session.endCall();
      await pumpEventQueue();
      expect(session.showingSummary, isFalse, reason: 'no conversation to sum');
      expect(released, hasLength(1));
    });

    test(
      'disposal before the timer fires neither crashes nor double-releases',
      () async {
        final (session, released) = await answeredThenEnded();
        expect(session.showingSummary, isTrue);
        session.dispose();
        await Future<void>.delayed(
          CallSession.summaryLifetime + const Duration(milliseconds: 300),
        );
        await pumpEventQueue();
        expect(released.length, lessThanOrEqualTo(1));
      },
    );
  });

  group('a finished call reports its connected time', () {
    Future<(DosageAudioBuffer, CallSession)> up({
      required bool answered,
      CallCaptureService? capture,
      bool siblingCarriesOn = false,
      String? activityRoomId,
      Map<String, String> flags = const {
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'DOSAGE_VOICE_MESSAGES_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    }) async {
      dotenv.testLoad(mergeWith: flags);
      final client = await _bareClient();
      // Refuses every send, so what was reported stays in the buffer to read.
      final buffer = DosageAudioBuffer(
        httpClient: MockClient((_) async => throw const SocketException('x')),
      );
      DosageAudioBuffer.debugPutAccount(client.userID!, buffer);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: matrix.Room(id: '!dm:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: capture ?? CallCaptureService(sink: _NullSink()),
        recordOverride: _SpyRecord(),
        activityRoomId: activityRoomId,
      );
      await pumpEventQueue();
      if (answered) {
        final roster = media.fakeRoster!;
        roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
        roster.recompute();
        await pumpEventQueue();
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (siblingCarriesOn) {
        // One of this account's other devices claims the call: this one is
        // chosen against and leaves.
        final roster = media.fakeRoster!;
        final sib = '${client.userID}:SIBLINGDEV';
        roster.identities = {...roster.identities, sib};
        roster.attributes = {
          sib: {CallRoster.chosenAttribute: 'yes'},
        };
        roster.recompute();
        await pumpEventQueue();
      }
      session.endCall();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();
      return (buffer, session);
    }

    tearDown(DosageAudioBuffer.debugResetAccounts);

    // Every call the buffer holds: not sealed yet, or sealed by the flush that
    // goes out when a call is recorded.
    List<DosageCallTime> reported(DosageAudioBuffer buffer) => [
      ...buffer.bufferedCalls,
      for (final batch in buffer.pendingBatches) ...batch.calls,
    ];

    test('an answered call writes one signal, in its own room', () async {
      final (buffer, session) = await up(answered: true);
      final call = reported(buffer).single;
      expect(call.roomId, '!dm:server');
      expect(call.connectedMs, session.call.talkDuration.inMilliseconds);
      expect(call.connectedMs, greaterThan(0));
      session.dispose();
      await pumpEventQueue();
      expect(reported(buffer), hasLength(1), reason: 'and dispose adds none');
    });

    // A call played as an activity: its minutes are the session's, as its
    // words are, so the session's speaking time counts the call.
    test('an activity call writes its signal in the session', () async {
      final (buffer, session) = await up(
        answered: true,
        activityRoomId: '!activity:server',
      );
      expect(reported(buffer).single.roomId, '!activity:server');
      session.dispose();
      await pumpEventQueue();
    });

    // Live listening is credited for a bot call only, for now: neither a
    // friend's activity call nor a plain direct call writes call listening.
    test('a friend activity call and a plain direct call write no call '
        'listening', () async {
      for (final activityRoomId in [null, '!activity:server']) {
        final (buffer, session) = await up(
          answered: true,
          activityRoomId: activityRoomId,
        );
        expect(reported(buffer), hasLength(1), reason: 'the call time is');
        expect(
          [
            ...buffer.bufferedEvents,
            for (final batch in buffer.pendingBatches) ...batch.events,
          ].where((e) => e.category == DosageListeningCategory.callRecording),
          isEmpty,
        );
        session.dispose();
        await pumpEventQueue();
        DosageAudioBuffer.debugResetAccounts();
      }
    });

    // The minutes used to wait on hang-up's teardown, which waits on
    // speech-to-text: an app closed in that window lost the call (#9724).
    test('the time is written at hang-up, not after transcription', () async {
      final (buffer, session) = await up(
        answered: true,
        capture: _HangingCapture(),
      );
      expect(reported(buffer), hasLength(1));
      expect(
        reported(buffer).single.connectedMs,
        session.call.talkDuration.inMilliseconds,
      );
    });

    test('a device that did not carry on writes no time', () async {
      final (buffer, session) = await up(
        answered: true,
        siblingCarriesOn: true,
      );
      expect(session.call.talkStartedAt, isNotNull, reason: 'it did talk');
      expect(session.call.carriedOn, isFalse);
      expect(reported(buffer), isEmpty);
    });

    test('a call nobody answered reports nothing', () async {
      final (buffer, _) = await up(answered: false);
      expect(reported(buffer), isEmpty);
    });

    test('with the flag off nothing is kept', () async {
      final (buffer, _) = await up(
        answered: true,
        flags: const {
          'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
          'DOSAGE_SIGNALS_ENABLED': 'true',
          'DOSAGE_VOICE_MESSAGES_ENABLED': 'false',
          'TEACHER_BFF_API': 'https://bff.test.example',
        },
      );
      expect(reported(buffer), isEmpty);
    });
  });

  group('a finished call always leaves a card', () {
    // The record's own tests cover HOW a card is written. Nothing checked
    // that the SESSION writes one, and a browser run found a call both sides
    // agreed had happened, answered and hung up, with no card on either side.
    test('an answered call that is hung up writes exactly one', () async {
      final client = await _bareClient();
      final calls = _FakeCalls(client);
      final media = _FakeMedia();
      final spy = _SpyRecord();
      final session = CallSession.start(
        room: matrix.Room(id: '!card:server', client: client),
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
        recordOverride: spy,
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();

      session.endCall();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();

      expect(spy.cards.length, 1, reason: 'one call, one card');
      expect(spy.cards.single.answered, isTrue);
      expect(spy.cards.single.declined, isFalse);
    });

    // What the card says about video is read off the camera toggle's ANSWER,
    // not off anything standing in for it. The claim goes in the conversation
    // and stays there, so a camera that never opened must not be recorded as
    // one that did -- and a toggle the media refuses returns just as quietly as
    // one that worked.
    Future<List<({bool answered, bool declined, bool write, bool video})>>
    cardsAfterTurningTheCameraOn({required bool cameraTakes}) async {
      final client = await _bareClient();
      final media = _FakeMedia()..cameraTakes = cameraTakes;
      final spy = _SpyRecord();
      final session = CallSession.start(
        room: matrix.Room(id: '!card:server', client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
        recordOverride: spy,
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();

      await session.toggleCamera();

      session.endCall();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();
      return spy.cards;
    }

    test('a camera that came on makes it a video call', () async {
      final cards = await cardsAfterTurningTheCameraOn(cameraTakes: true);
      expect(cards, hasLength(1));
      expect(cards.single.video, isTrue);
    });

    test('a camera that did NOT come on leaves it a voice call', () async {
      // The toggle refused and said so, which is the only difference between
      // this call and the one above. Recorded as video, the conversation would
      // show a video call the learner never had a picture on.
      final cards = await cardsAfterTurningTheCameraOn(cameraTakes: false);
      expect(cards, hasLength(1));
      expect(
        cards.single.video,
        isFalse,
        reason: 'a camera that never opened is not a video call',
      );
    });

    test('a call that FAILED is recorded where every other one is', () async {
      // Failure used to leave by a different door. `dismissFailed` recorded
      // the call, which reaches the record but not the card path -- and the
      // card path is where the immediate write and the survivor check both
      // live. So a failed call could never recover a dead writer's card, and
      // one whose learner closed the tab rather than pressing the X was
      // recorded only if something else happened to dispose the session.
      // Which of the two owns "what does this call leave" had drifted; the
      // answer is whichever sees the call's fate, and only one of them does.
      final client = await _bareClient();
      final spy = _SpyRecord();
      final session = CallSession.start(
        room: matrix.Room(id: '!card:server', client: client),
        video: false,
        callService: _UnjoinableCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        // Rung, so this is a call that mattered whatever became of it.
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
        recordOverride: spy,
      );
      await pumpEventQueue();

      expect(session.isFailed, isTrue, reason: 'the call did fail');
      // Deliberately BEFORE any dismissal: the record hears about the call
      // when it ends, not when the learner gets round to closing it.
      expect(
        spy.cards,
        hasLength(1),
        reason: 'a failed call goes through the same door as an ended one',
      );
      expect(
        spy.cards.single.write,
        isFalse,
        reason: 'a callee still writes no card of its own',
      );
      expect(spy.cards.single.answered, isFalse);
    });
  });

  group('a ring that never went out', () {
    // pangeachat/.github#410: the membership echo can time out and, unlike
    // the ordinary case, the late-anchor retry ActiveCall runs afterwards can
    // ALSO come back empty -- the ring is truly never sent, no push ever
    // goes out, the callee's phone never rings. But reaching the SFU on our
    // own end does not depend on that echo, so the call still climbs to
    // CallStage.connected regardless. Treating "we reached the SFU" as proof
    // the call mattered wrote "No answer" for a call the other person was
    // never told about -- an answer nobody was ever asked to give.
    test('leaves no card; nobody was ever told about it', () async {
      final client = await _bareClient();
      final calls = _NeverEchoesCalls(client);
      final media = _FakeMedia();
      final spy = _SpyRecord();
      final session = CallSession.start(
        room: matrix.Room(id: '!phantom:server', client: client),
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
        recordOverride: spy,
      );
      await pumpEventQueue();

      // Nobody ever joined -- there was nobody left to answer, because
      // nobody was ever told this call existed.
      session.endCall();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();

      expect(
        spy.cards,
        isEmpty,
        reason:
            'the ring never reached the other side; recording "no answer" '
            'would state an answer that was never asked for',
      );
    });

    // The card is only half of what a call leaves behind. Nothing checked the
    // other half, and the session's own refusal to record a phantom call used
    // to be a return statement here rather than something the record was
    // told -- so the record went on publishing and crediting on its own
    // whenever anything called it directly, and what kept the room clean was
    // that a ring which never went out leaves no membership to key a half to.
    // Read through the ROOM, which sees every kind of event, rather than
    // through a spy on one method.
    test('and leaves nothing else in the room either', () async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!phantom:server', client: client);
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _NeverEchoesCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();

      session.endCall();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();

      expect(
        room.sent,
        isEmpty,
        reason: 'a call nobody was told about writes nothing anywhere',
      );
    });

    // The same broken ring on a call somebody HAD already been rung for. The
    // peer rings us and their app dies before it can write the card; the
    // membership they left behind still reads as calling, so our call back
    // looks like glare and the tie-break hands the writing to the dead
    // device. Our own ring never goes out either. Every ingredient of the
    // survivor recovery is present -- and asking only whether OUR ring went
    // out concluded the call had rung nobody, so the card was never written
    // and the survivor check was never even scheduled. Their ring is a ring.
    test('their ring still counts, even when ours never went out', () async {
      final client = await _bareClient();
      client.accountData['m.direct'] = matrix.BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:fakeServer.notExisting': ['!r:server'],
        },
      );
      final room = _RecordingRoom(id: '!r:server', client: client);
      final calls = _NeverEchoesCalls(client);
      final session = CallSession.start(
        room: room,
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        // We placed this one, so there is no ring of theirs to answer -- only
        // the one that arrives mid-placement.
        notificationEventId: null,
        callerMembershipEventId: null,
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      await calls.peerAlsoCalls(room);
      await pumpEventQueue();
      expect(
        session.hadPeer,
        isFalse,
        reason: 'nobody ever joined; their device was already gone',
      );

      session.timelineEventsOverride = () async => const [];
      session.endCall();
      await pumpEventQueue();
      await session.survivorCheckNowForTest();

      expect(
        room.cards,
        hasLength(1),
        reason: 'their ring reached this device, and it left no trace',
      );
      expect(
        room.cards.single['answered'],
        isFalse,
        reason:
            'nobody picked it up, and the survivor may not pretend they '
            'did',
      );
      expect(
        room.cards.single[CallRecord.callKeyField],
        r'$their-membership',
        reason: 'and it is stamped with the call BOTH sides would key on',
      );
    });
  });

  group('a call nobody can hear', () {
    // The one failure on this screen a learner cannot discover for
    // themselves: the call is up, the timer runs, and the other person hears
    // silence. It must be said out loud.
    test('says so, rather than looking like an ordinary call', () async {
      final client = await _bareClient();
      final calls = _FakeCalls(client);
      final media = _FakeMedia()..refuseCapture = true;
      final session = CallSession.start(
        room: matrix.Room(id: '!mute:server', client: client),
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      expect(session.microphoneRefused, isTrue);
    });
  });

  group('a video call whose camera never opened', () {
    test('does not claim the camera is on', () async {
      final client = await _bareClient();
      final calls = _FakeCalls(client);
      final media = _FakeMedia()..refuseCamera = true;
      final session = CallSession.start(
        room: matrix.Room(id: '!cam:server', client: client),
        video: true,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      expect(
        session.cameraOn,
        isFalse,
        reason: 'the control must show the camera the call actually has',
      );
    });

    test('a camera that did open is still reported on', () async {
      final client = await _bareClient();
      final calls = _FakeCalls(client);
      final session = CallSession.start(
        room: matrix.Room(id: '!cam2:server', client: client),
        video: true,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      expect(session.cameraOn, isTrue);
    });
  });

  group('a toggle the media refused', () {
    // Every one of these is a toggle that came back WITHOUT throwing, having
    // changed nothing. Not throwing was read as having worked, so the screen
    // and the recorder both followed the request rather than the effect.
    Future<(CallSession, _FakeMedia, _GateSpyCapture)> callInProgress(
      String id,
    ) async {
      final client = await _bareClient();
      final media = _FakeMedia();
      final capture = _GateSpyCapture();
      final session = CallSession.start(
        room: matrix.Room(id: id, client: client),
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: capture,
      );
      await pumpEventQueue();
      return (session, media, capture);
    }

    test('an unmute that never published leaves the call muted', () async {
      final (session, media, capture) = await callInProgress('!unmute:server');
      await session.toggleMute();
      expect(session.muted, isTrue, reason: 'the mute itself still works');

      media.micTakes = false;
      await session.toggleMute();

      expect(
        session.muted,
        isTrue,
        reason: 'the button must not say a learner nobody can hear is heard',
      );
      expect(capture.gate, [
        true,
      ], reason: 'an unmute that did not take leaves the recorder gate up');
    });

    test('a mute still mutes when there was nothing left to stop', () async {
      // The other half of the same answer, and the half an over-broad reading
      // breaks: turning the microphone OFF answers whether there WAS a
      // publication to stop, so false is a call whose room has already gone.
      // Refusing the mute on that would leave a learner unable to mute at all.
      final (session, media, capture) = await callInProgress('!mute:server');
      media.muteFindsAPublication = false;

      await session.toggleMute();

      expect(session.muted, isTrue);
      expect(capture.gate, [true], reason: 'and the gate goes up with it');
    });

    test('a camera that never opened leaves the control off', () async {
      final (session, media, _) = await callInProgress('!cam3:server');
      media.cameraTakes = false;

      await session.toggleCamera();

      expect(
        session.cameraOn,
        isFalse,
        reason:
            'a camera-on control offers to turn OFF a picture that never '
            'came, and the first press then turns nothing off',
      );
    });

    test('and a camera that did open turns the control on', () async {
      // The control. Without it every assertion above would still hold with
      // the toggle removed altogether.
      final (session, _, _) = await callInProgress('!cam4:server');

      await session.toggleCamera();

      expect(session.cameraOn, isTrue);
    });
  });

  group('the summary that follows a call', () {
    // Reported from the phone: the timer ran to 1:08, the call ended, and the
    // summary said 0:14. It was showing the segmented talk time, which after
    // a rejoin counts only the stretch since returning -- so the number the
    // learner had just been watching vanished.
    test(
      'shows the length of the CALL, not the stretch since a rejoin',
      () async {
        final client = await _bareClient();
        final calls = _FakeCalls(client);
        final media = _FakeMedia();
        final session = CallSession.start(
          room: matrix.Room(id: '!sum:server', client: client),
          video: false,
          callService: calls,
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async {},
          onReleased: (_) {},
          rejoinAnchor: r'$original-membership',
          // Returned to a call that began a minute and eight seconds ago.
          rejoinSince: DateTime.now().subtract(const Duration(seconds: 68)),
          mediaOverride: media,
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        await pumpEventQueue();
        final roster = media.fakeRoster!;
        roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
        roster.recompute();
        await pumpEventQueue();

        expect(
          session.callDuration.inSeconds,
          closeTo(68, 4),
          reason: 'the summary follows the clock the learner was watching',
        );
        expect(
          session.call.talkDuration.inSeconds,
          lessThan(20),
          reason: 'the talk time really is only the stretch since returning',
        );
      },
    );
  });

  group('the clock both people read', () {
    // The breadcrumb was written by THIS device's clock, and the timer
    // subtracts from that same clock. `origin_server_ts` is the SERVER's: a
    // device two minutes off it read two minutes into a thirty-second call
    // while the other side still read thirty seconds.
    test('the breadcrumb clock wins over the server clock', () async {
      final client = await _bareClient();
      final calls = _FakeCalls(client);
      // What the server would say -- wrong by two minutes on this device.
      calls.membershipWrittenAtValue = DateTime.now().subtract(
        const Duration(minutes: 2, seconds: 30),
      );
      final media = _FakeMedia();
      final session = CallSession.start(
        room: matrix.Room(id: '!clock:server', client: client),
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        rejoinAnchor: r'$original-membership',
        rejoinSince: DateTime.now().subtract(const Duration(seconds: 30)),
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();

      final shown = DateTime.now().difference(session.callStartedAt!);
      expect(
        shown.inSeconds,
        closeTo(30, 3),
        reason: 'the device that wrote the crumb reads its own clock',
      );
    });

    test(
      'a rejoined session continues the call, it does not restart it',
      () async {
        // A learner who refreshed watched 0:00 while the other side read 4:12 --
        // one call, two answers. The rejoin carries the call's own start.
        final client = await _bareClient();
        final calls = _FakeCalls(client);
        calls.membershipWrittenAtValue = DateTime.now().subtract(
          const Duration(minutes: 4, seconds: 12),
        );
        final media = _FakeMedia();
        final session = CallSession.start(
          room: matrix.Room(id: '!r:server', client: client),
          video: false,
          callService: calls,
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async {},
          onReleased: (_) {},
          rejoinAnchor: r'$original-membership',
          mediaOverride: media,
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        await pumpEventQueue();
        final roster = media.fakeRoster!;
        roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
        roster.recompute();
        await pumpEventQueue();

        final shown = DateTime.now().difference(session.callStartedAt!);
        expect(
          shown.inSeconds,
          greaterThan(240),
          reason: 'the clock reads where the call actually is',
        );
        // The CARD is a different quantity and must not inherit the gap.
        expect(
          session.talkDuration,
          lessThan(const Duration(seconds: 5)),
          reason: 'talk time is what anyone could hear, not wall clock',
        );
      },
    );
  });

  group('the call identity every writer shares', () {
    test('a plain call: the placer, keyed by its own membership', () {
      final id = CallSession.resolveCallIdentity(
        placed: true,
        peerAlsoPlaced: false,
        myUserId: '@me:s',
        peerUserId: '@peer:s',
        ownMembershipId: r'$mine',
        peerRingMembershipId: null,
        callerMembershipEventId: null,
      );
      expect(id.key, r'$mine');
      expect(id.caller, '@me:s');
    });

    test('the answerer: keyed by the ring, the caller named', () {
      final id = CallSession.resolveCallIdentity(
        placed: false,
        peerAlsoPlaced: false,
        myUserId: '@me:s',
        peerUserId: '@peer:s',
        ownMembershipId: r'$mine',
        peerRingMembershipId: null,
        callerMembershipEventId: r'$theirs',
      );
      expect(id.key, r'$theirs');
      expect(id.caller, '@peer:s');
    });

    test('glare: BOTH sides stamp the tie-break winner, not themselves', () {
      // '@a' beats '@b'. The winner keys by its own membership; the loser by
      // the membership the winner's simultaneous ring named. `placedCall ?
      // me : peer` here would have named the LOSER on the loser's card.
      final winner = CallSession.resolveCallIdentity(
        placed: true,
        peerAlsoPlaced: true,
        myUserId: '@a:s',
        peerUserId: '@b:s',
        ownMembershipId: r'$a-membership',
        peerRingMembershipId: r'$b-membership',
        callerMembershipEventId: null,
      );
      final loser = CallSession.resolveCallIdentity(
        placed: true,
        peerAlsoPlaced: true,
        myUserId: '@b:s',
        peerUserId: '@a:s',
        ownMembershipId: r'$b-membership',
        peerRingMembershipId: r'$a-membership',
        callerMembershipEventId: null,
      );
      expect(winner.key, r'$a-membership');
      expect(loser.key, r'$a-membership', reason: 'one call, one key');
      expect(winner.caller, '@a:s');
      expect(loser.caller, '@a:s', reason: 'the card names the winner');
    });

    test(
      'the sub-millisecond glare: both derived joiners still share a key',
      () {
        // Each side saw the other in the SFU before deciding, so neither
        // placed -- and neither fast-writes. The shared key is what lets the
        // survivor path write the card that used to go missing entirely.
        final a = CallSession.resolveCallIdentity(
          placed: false,
          peerAlsoPlaced: true,
          myUserId: '@a:s',
          peerUserId: '@b:s',
          ownMembershipId: r'$a-membership',
          peerRingMembershipId: r'$b-membership',
          callerMembershipEventId: null,
        );
        final b = CallSession.resolveCallIdentity(
          placed: false,
          peerAlsoPlaced: true,
          myUserId: '@b:s',
          peerUserId: '@a:s',
          ownMembershipId: r'$b-membership',
          peerRingMembershipId: r'$a-membership',
          callerMembershipEventId: null,
        );
        expect(a.key, r'$a-membership');
        expect(b.key, r'$a-membership', reason: 'one call, one key');
        expect(a.caller, '@a:s');
        expect(b.caller, '@a:s');
      },
    );
  });
  group('a call the learner moved between their devices (#9173)', () {
    // This device's SFU join, ten minutes before every sibling's whole-second
    // join the fake roster reports (2026-08-29 12:00 UTC): far past the ring.
    final myJoin = DateTime.utc(2026, 8, 29, 11, 50).millisecondsSinceEpoch;

    test('the device it moved on from publishes its stretch, linked to the '
        'device it went to, and writes no card', () async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      media.anchorClocksTo((secondsMs: myJoin, ms: 0));
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      // A conversation first...
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      // ...then the learner picks up their other device and chooses it.
      final sib = '${client.userID}:SIBLINGDEV';
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV', sib};
      roster.attributes = {
        sib: {CallRoster.chosenAttribute: 'yes'},
      };
      roster.recompute();
      await pumpEventQueue();
      await pumpEventQueue();

      expect(session.call.outcome, CallOutcome.movedToOtherDevice);
      expect(session.call.isPredecessor, isTrue);
      final halves = [
        for (var i = 0; i < room.sent.length; i++)
          if (room.sentTypes[i] == CallTranscriptContent.relType) room.sent[i],
      ];
      expect(halves, hasLength(1), reason: 'its stretch is nobody else\'s');
      expect(halves.single['handed_over_to'], 'SIBLINGDEV');
      expect(halves.single.containsKey('continued_from'), isFalse);
      expect(session.audioHalfLinksForTest, (
        continuedFrom: null,
        handedOverTo: 'SIBLINGDEV',
      ), reason: 'the audio half carries the same links');
      expect(room.cards, isEmpty, reason: 'the call is not over');
      // Credit is written by the same finish as the half; with no words
      // transcribed here there are no uses to credit, so the half is what
      // shows the finish ran.
      session.dispose();
      await pumpEventQueue();
    });

    test('the recorder holds the links BEFORE the record finishes, so the '
        'durable copy it makes first carries them', () async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final record = _LinkSpyRecord();
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: r'$ring',
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
        recordOverride: record,
      );
      record.linksNow = () => session.audioHalfLinksForTest;
      media.anchorClocksTo((secondsMs: myJoin, ms: 0));
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      final sib = '${client.userID}:SIBLINGDEV';
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV', sib};
      roster.attributes = {
        sib: {CallRoster.chosenAttribute: 'yes'},
      };
      roster.recompute();
      await pumpEventQueue();
      await pumpEventQueue();

      expect(record.linksAtFinish, [
        (continuedFrom: null, handedOverTo: 'SIBLINGDEV'),
      ]);
      session.dispose();
      await pumpEventQueue();
    });

    test('the device that PLACED the call writes no card for it when it '
        'moves on: the call is not over', () async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
        tonesOverride: RingPlayer(sound: _FakeSound()),
      );
      media.anchorClocksTo((secondsMs: myJoin, ms: 0));
      await pumpEventQueue();
      expect(session.placedCall, isTrue);
      final roster = media.fakeRoster!;
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
      roster.recompute();
      await pumpEventQueue();
      final sib = '${client.userID}:SIBLINGDEV';
      roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV', sib};
      roster.attributes = {
        sib: {CallRoster.chosenAttribute: 'yes'},
      };
      roster.recompute();
      await pumpEventQueue();
      await pumpEventQueue();

      expect(session.call.outcome, CallOutcome.movedToOtherDevice);
      expect(session.call.isPredecessor, isTrue);
      expect([
        for (var i = 0; i < room.sent.length; i++)
          if (room.sentTypes[i] == CallTranscriptContent.relType) room.sent[i],
      ], hasLength(1));
      expect(room.cards, isEmpty, reason: 'the call carries on elsewhere');
      session.dispose();
      await pumpEventQueue();
    });

    for (final where in [
      CallAudioContent.relType,
      CallTranscriptContent.relType,
    ]) {
      test('the device it moved on to links its half to the one it continued, '
          'once that half is in the room ($where)', () async {
        final client = await _bareClient();
        final room = _RecordingRoom(id: '!r:server', client: client);
        final media = _FakeMedia();
        final session = CallSession.start(
          room: room,
          video: false,
          callService: _FakeCalls(client),
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async {},
          onReleased: (_) {},
          notificationEventId: r'$ring',
          callerMembershipEventId: r'$caller-membership',
          mediaOverride: media,
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        final asked = <String>[];
        session.relatedEventsOverride = (key, relType) async {
          asked.add(relType);
          // Only the relation under test holds the sibling's half.
          if (relType != where) return const [];
          return [
            // Another account's half handed to us is not ours to continue.
            matrix.MatrixEvent(
              type: relType,
              content: {'device_id': 'FRIENDDEV', 'handed_over_to': 'GHTYAJCE'},
              eventId: r'$theirs',
              senderId: '@friend:fakeServer.notExisting',
              originServerTs: DateTime.now(),
            ),
            matrix.MatrixEvent(
              type: relType,
              content: {
                'device_id': 'SIBLINGDEV',
                'handed_over_to': 'GHTYAJCE',
              },
              eventId: r'$sibling-half',
              senderId: client.userID!,
              originServerTs: DateTime.now(),
            ),
          ];
        };
        await pumpEventQueue();
        final roster = media.fakeRoster!;
        final sib = '${client.userID}:SIBLINGDEV';
        roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV', sib};
        roster.attributes = {
          sib: {CallRoster.chosenAttribute: 'no'},
        };
        roster.recompute();
        await pumpEventQueue();
        // The sibling leaves: this device is the one the call carries on.
        roster.identities = {'@friend:fakeServer.notExisting:FRIENDDEV'};
        roster.recompute();
        await pumpEventQueue();
        expect(session.call.carriedOn, isTrue);

        session.endCall();
        await pumpEventQueue();
        await pumpEventQueue();
        final halves = [
          for (var i = 0; i < room.sent.length; i++)
            if (room.sentTypes[i] == CallTranscriptContent.relType)
              room.sent[i],
        ];
        expect(halves, hasLength(1));
        expect(halves.single['continued_from'], 'SIBLINGDEV');
        expect(halves.single.containsKey('handed_over_to'), isFalse);
        expect(session.audioHalfLinksForTest, (
          continuedFrom: 'SIBLINGDEV',
          handedOverTo: null,
        ), reason: 'the audio half carries the same links');
        expect(asked, isNotEmpty);
        session.dispose();
        await pumpEventQueue();
      });
    }

    test(
      'a device that never shared the call with a sibling does not look',
      () async {
        final (session, _, _) = await build();
        var looked = false;
        session.relatedEventsOverride = (key, relType) async {
          looked = true;
          return const [];
        };
        session.endCall();
        await pumpEventQueue();
        await pumpEventQueue();
        expect(looked, isFalse);
      },
    );

    test('which own half it continued from is read strictly', () {
      matrix.MatrixEvent half(String sender, Map<String, Object?> content) =>
          matrix.MatrixEvent(
            type: CallTranscriptContent.relType,
            content: content,
            eventId: r'$e',
            senderId: sender,
            originServerTs: DateTime.now(),
          );
      String? from(List<matrix.MatrixEvent> events) =>
          CallSession.handedOverFrom(events, me: '@me:s', myDeviceId: 'MINE');
      expect(
        from([
          half('@me:s', {'device_id': 'PHONE', 'handed_over_to': 'MINE'}),
        ]),
        'PHONE',
      );
      expect(
        from([
          half('@me:s', {'device_id': 'PHONE', 'handed_over_to': 'OTHER'}),
        ]),
        isNull,
      );
      expect(
        from([
          half('@you:s', {'device_id': 'PHONE', 'handed_over_to': 'MINE'}),
        ]),
        isNull,
      );
      expect(
        from([
          half('@me:s', {'device_id': 'MINE', 'handed_over_to': 'MINE'}),
        ]),
        isNull,
      );
    });
  });

  group(
    'two devices, one call -- a leave that did not carry on writes nothing',
    () {
      Future<(_RecordingRoom, int Function(), CallSession)>
      upThenSiblingClaims() async {
        final client = await _bareClient();
        final room = _RecordingRoom(id: '!r:server', client: client);
        final media = _FakeMedia();
        var analyticsCalls = 0;
        final session = CallSession.start(
          room: room,
          video: false,
          callService: _FakeCalls(client),
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async => analyticsCalls++,
          onReleased: (_) {},
          callerMembershipEventId: r'$caller-membership',
          mediaOverride: media,
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        await pumpEventQueue();
        // One of THIS account's other devices publishes a claim: this device is
        // chosen against and leaves as MOVED.
        final roster = media.fakeRoster!;
        final sib = '${client.userID}:SIBLINGDEV';
        roster.identities = {sib};
        roster.attributes = {
          sib: {CallRoster.chosenAttribute: 'yes'},
        };
        roster.recompute();
        await pumpEventQueue();
        return (room, () => analyticsCalls, session);
      }

      test('a moved leave writes no card, no half, and no analytics', () async {
        final (room, analytics, session) = await upThenSiblingClaims();
        expect(
          session.call.outcome,
          CallOutcome.movedToOtherDevice,
          reason: 'a sibling claim is positive evidence the call moved',
        );
        expect(
          room.cards,
          isEmpty,
          reason: 'a device that did not carry on leaves no card',
        );
        expect(room.sent, isEmpty, reason: 'nor a transcript half');
        expect(analytics(), 0, reason: 'nor any analytics (keeps nothing)');
      });

      // The bug this pins: `_onCallChanged` correctly routes a non-carrying
      // device away from `_finishRecording` (call_session.dart:669), but that
      // is not the only caller. In production `_handover` schedules
      // `onReleased` on a microtask (call_session.dart:1117) and
      // `widgets/matrix.dart`'s `onReleased` always calls `session.dispose()`
      // -- and `dispose` used to call `_finishRecording` UNCONDITIONALLY,
      // which still writes because `_finish` never latches
      // `_recordingFinished`. So the card/half/analytics guard above passed
      // even while the SAME session, moments later, wrote them all anyway.
      test(
        'a moved leave STILL writes nothing once the session is disposed',
        () async {
          final (room, analytics, session) = await upThenSiblingClaims();
          session.dispose();
          await pumpEventQueue();
          expect(
            room.cards,
            isEmpty,
            reason:
                'a device that did not carry on leaves no card, even from '
                'dispose()',
          );
          expect(
            room.sent,
            isEmpty,
            reason:
                'nor a transcript half, even from dispose() (keeps nothing)',
          );
          expect(
            analytics(),
            0,
            reason: 'nor any analytics, even from dispose() (keeps nothing)',
          );
        },
      );

      // The second way of not carrying on (doc "keeps nothing"): nobody has
      // chosen yet. Reaching the ACTUAL 20s give-up timer needs real wall-clock
      // time this suite has no seam to fake, but the defect lives entirely
      // downstream of `carriedOn` being false -- how it got there does not
      // matter to `_finishRecording`. A device the ownership arbiter is
      // holding, torn down (logout, app teardown) before the ambiguity ever
      // resolves, is the same "ended while held, nobody chose" shape the timer
      // itself would eventually produce, reached without waiting for it.
      test('a device still held -- nobody has chosen -- writes nothing if torn '
          'down before it resolves', () async {
        final client = await _bareClient();
        final room = _RecordingRoom(id: '!r:server', client: client);
        final media = _FakeMedia();
        var analyticsCalls = 0;
        final session = CallSession.start(
          room: room,
          video: false,
          callService: _FakeCalls(client),
          transcribe: (request) async =>
              SpeechToTextResponseModel(results: const []),
          userL1: 'en',
          userL2: 'es',
          analytics: (eventId, uses, language) async => analyticsCalls++,
          onReleased: (_) {},
          callerMembershipEventId: r'$caller-membership',
          mediaOverride: media,
          captureOverride: CallCaptureService(sink: _NullSink()),
        );
        await pumpEventQueue();
        // A sibling is present and PARTICIPATING -- it has published its
        // unconditional `no` -- so this is the ordinary choice prompt, not
        // the older-version one, and neither device has claimed anything.
        final roster = media.fakeRoster!;
        final sib = '${client.userID}:SIBLINGDEV';
        roster.identities = {sib};
        roster.attributes = {
          sib: {CallRoster.chosenAttribute: 'no'},
        };
        roster.recompute();
        await pumpEventQueue();
        expect(
          session.mediaHeld,
          isTrue,
          reason: 'a participating sibling holds this device',
        );
        expect(
          session.call.carriedOn,
          isFalse,
          reason:
              'held, and this device has not claimed -- it has not '
              'carried on',
        );
        // The learner logs out, or the app tears down, before either
        // device resolves the ambiguity by hand or by timer.
        session.dispose();
        await pumpEventQueue();
        expect(
          room.cards,
          isEmpty,
          reason: 'a device that never carried on leaves no card',
        );
        expect(room.sent, isEmpty, reason: 'nor a transcript half');
        expect(
          analyticsCalls,
          0,
          reason: 'nor any analytics -- it never carried on (keeps nothing)',
        );
      });
    },
  );
  group('two devices -- the hold never reopens media on a leaving device', () {
    // A VIDEO session (camera intent on), brought up and then HELD by a silent
    // sibling. cameraOpened is reset after the hold so only a later reopen shows.
    Future<(_FakeMedia, CallSession)> upVideoHeld() async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: room,
        video: true,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      final roster = media.fakeRoster!;
      roster.identities = {'${roster.myUserId}:SIBLINGDEV'};
      roster.attributes = {'${roster.myUserId}:SIBLINGDEV': const {}};
      roster.recompute();
      await pumpEventQueue();
      expect(session.mediaHeld, isTrue, reason: 'a sibling holds this device');
      media.cameraOpened = false;
      return (media, session);
    }

    test('a MOVED leave does not reopen the camera during teardown', () async {
      final (media, session) = await upVideoHeld();
      final roster = media.fakeRoster!;
      // The sibling claims: this device is chosen against and leaves as MOVED.
      roster.attributes = {
        '${roster.myUserId}:SIBLINGDEV': {CallRoster.chosenAttribute: 'yes'},
      };
      roster.recompute();
      await pumpEventQueue();
      expect(session.call.outcome, CallOutcome.movedToOtherDevice);
      expect(
        media.cameraOpened,
        isFalse,
        reason: 'a device on its way out must not republish its camera',
      );
    });

    test('the SURVIVING device restores the camera on resume', () async {
      final (media, session) = await upVideoHeld();
      final roster = media.fakeRoster!;
      // The sibling leaves: this device is the survivor and resumes.
      roster.identities = {};
      roster.recompute();
      await pumpEventQueue();
      expect(
        media.cameraOpened,
        isTrue,
        reason: 'the survivor restores the learner camera intent',
      );
    });
  });

  group('two devices -- the prompt comes to the front (#9168)', () {
    // The prompt waits one presence tick of REAL time, and is only re-read on
    // the call's own presence clock: the arbiter reads DateTime.now(), which no
    // fake clock reaches, and a recompute with nothing changed notifies nobody.
    Future<void> waitForPrompt(CallSession session) async {
      final deadline = DateTime.now().add(kPromptTick * 4);
      while (session.ownershipPrompt == null &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    Future<(_FakeMedia, CallSession)> upWithSibling({
      required bool minimized,
      bool chatShowing = false,
    }) async {
      final client = await _bareClient();
      final room = _RecordingRoom(id: '!r:server', client: client);
      final media = _FakeMedia();
      final session = CallSession.start(
        room: room,
        video: false,
        callService: _FakeCalls(client),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        callerMembershipEventId: r'$caller-membership',
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      await pumpEventQueue();
      if (chatShowing) session.attachPresenter();
      if (minimized) session.minimize();

      // A participating sibling: the ordinary choice prompt.
      final roster = media.fakeRoster!;
      final sib = '${roster.myUserId}:SIBLINGDEV';
      roster.identities = {sib};
      roster.attributes = {
        sib: {CallRoster.chosenAttribute: 'no'},
      };
      roster.recompute();
      await pumpEventQueue();
      await waitForPrompt(session);
      expect(session.ownershipPrompt, isNotNull);
      return (media, session);
    }

    void siblingLeaves(_FakeMedia media) {
      media.fakeRoster!
        ..identities = {}
        ..recompute();
    }

    test('a minimized call opens full screen, then goes back', () async {
      final (media, session) = await upWithSibling(minimized: true);
      expect(session.fullscreen, isTrue, reason: 'the mini tile has no prompt');
      expect(session.minimized, isFalse);

      siblingLeaves(media);
      await pumpEventQueue();
      expect(session.ownershipPrompt, isNull);
      expect(session.call.carriedOn, isTrue);
      expect(session.fullscreen, isFalse);
      expect(session.minimized, isTrue, reason: 'back to how it was');
    });

    test('a call whose chat is closed opens full screen too', () async {
      final (media, session) = await upWithSibling(minimized: false);
      expect(
        session.fullscreen,
        isTrue,
        reason: 'no chat is presenting it, so it was the floating tile',
      );

      siblingLeaves(media);
      await pumpEventQueue();
      expect(session.fullscreen, isFalse);
      expect(session.minimized, isFalse);
    });

    test('a call already showing its panel is left where it is', () async {
      final (_, session) = await upWithSibling(
        minimized: false,
        chatShowing: true,
      );
      expect(session.fullscreen, isFalse);
      expect(session.minimized, isFalse);
    });

    test('a view the learner changed while prompted is theirs', () async {
      final (media, session) = await upWithSibling(minimized: true);
      session.toggleFullscreen();
      expect(session.fullscreen, isFalse);

      siblingLeaves(media);
      await pumpEventQueue();
      expect(
        session.minimized,
        isFalse,
        reason: 'the learner left it expanded; nothing puts it back',
      );
    });

    test('a device chosen against keeps the full panel', () async {
      final (media, session) = await upWithSibling(minimized: true);
      final roster = media.fakeRoster!;
      roster.attributes = {
        '${roster.myUserId}:SIBLINGDEV': {CallRoster.chosenAttribute: 'yes'},
      };
      roster.recompute();
      await pumpEventQueue();

      expect(session.call.outcome, CallOutcome.movedToOtherDevice);
      expect(
        session.fullscreen,
        isTrue,
        reason: 'it is about to say the call continues on the other device',
      );
    });
  });

  group('caller ringback (#8807)', () {
    Future<CallSession> place({
      required _FakeSound fake,
      _FakeMedia? media,
      String? notificationEventId,
      String? rejoinAnchor,
      matrix.Client? client,
    }) async {
      final c = client ?? await _bareClient();
      return CallSession.start(
        room: matrix.Room(id: '!r:server', client: c),
        video: false,
        callService: _FakeCalls(c),
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        notificationEventId: notificationEventId,
        rejoinAnchor: rejoinAnchor,
        mediaOverride: media ?? _FakeMedia(),
        captureOverride: CallCaptureService(sink: _NullSink()),
        tonesOverride: RingPlayer(sound: fake),
      );
    }

    test(
      'loops the ringback while placing, then stops when the peer answers',
      () async {
        final client = await _bareClient();
        client.accountData['m.direct'] = matrix.BasicEvent(
          type: 'm.direct',
          content: {
            '@friend:fakeServer.notExisting': ['!r:server'],
          },
        );
        final media = _FakeMedia();
        final fake = _FakeSound();
        final session = await place(fake: fake, media: media, client: client);
        await pumpEventQueue();
        expect(
          fake.log,
          contains('start:sounds/ringback.mp3'),
          reason: 'placing a call loops the ringback tone, not call.ogg',
        );

        // The peer answers: they appear in the roster.
        media.fakeRoster!.identities = {
          '@friend:fakeServer.notExisting:FRIENDDEV',
        };
        media.fakeRoster!.recompute();
        await pumpEventQueue();
        expect(
          fake.log.last,
          'stop',
          reason: 'the ringback stops the moment they answer',
        );

        session.endCall();
        await pumpEventQueue();
      },
    );

    test(
      'plays the call-ended cue when a placing call is cut unanswered',
      () async {
        final fake = _FakeSound();
        final session = await place(fake: fake);
        await pumpEventQueue();
        expect(fake.log, contains('start:sounds/ringback.mp3'));

        session.endCall();
        await pumpEventQueue();
        expect(fake.log, contains('stop'), reason: 'the ringback is silenced');
        expect(
          fake.log.last,
          'once:sounds/call_ended.mp3',
          reason: 'a cut call ends on the call-ended cue',
        );
      },
    );

    test('an answerer never rings back', () async {
      final fake = _FakeSound();
      final session = await place(fake: fake, notificationEventId: r'$ring');
      await pumpEventQueue();
      expect(
        fake.log,
        isNot(anyElement(startsWith('start'))),
        reason: 'the one who answers does not ring itself',
      );
      session.endCall();
      await pumpEventQueue();
    });

    test('a rejoin never rings back', () async {
      final fake = _FakeSound();
      final session = await place(fake: fake, rejoinAnchor: r'$anchor');
      await pumpEventQueue();
      expect(
        fake.log,
        isNot(anyElement(startsWith('start'))),
        reason: 'rejoining an ongoing call is not placing a new one',
      );
      session.endCall();
      await pumpEventQueue();
    });

    test('disposing the session releases its tone player', () async {
      // Every terminal outcome touches the tone player, so a call that placed
      // one must DISPOSE it on teardown -- stopping it is not enough, or one
      // native AudioPlayer leaks per call.
      final fake = _FakeSound();
      final session = await place(fake: fake);
      await pumpEventQueue();
      expect(
        fake.log,
        contains('start:sounds/ringback.mp3'),
        reason: 'placing the call built the tone player',
      );

      session.dispose();
      await pumpEventQueue();
      expect(
        fake.log,
        contains('dispose'),
        reason: 'the session disposes its tone player, leaking no AudioPlayer',
      );
    });
  });

  group('a device joining a call under way (#9173)', () {
    const friendId = '@friend:fakeServer.notExisting';
    const friend = '$friendId:FRIENDDEV';
    const callerMembership = r'$caller-membership';

    Future<
      ({
        CallSession session,
        List<Map<String, Object?>> recorded,
        _FakeMedia media,
      })
    >
    join({
      CallInProgress? record,
      // Devices holding a live membership, as `userId|deviceId`. Written as
      // REFRESHED state events -- ids that differ from anything a record or a
      // ring names -- because two minutes into a call that is what room state
      // holds (client#9173).
      Set<String> liveDevices = const {},
      List<matrix.Event> Function(matrix.Room room)? timeline,
      List<matrix.MatrixEvent> clocks = const [],
      Map<String, matrix.Event> Function(matrix.Room room)? memberships,
    }) async {
      final client = await _bareClient();
      final room = matrix.Room(id: '!r:server', client: client);
      if (record != null) {
        room.roomAccountData[CallInProgress.type] = matrix.BasicEvent(
          type: CallInProgress.type,
          content: record.toJson(),
        );
      }
      for (final entry in liveDevices) {
        final [user, device] = entry.split('|');
        room.setState(
          matrix.Event(
            type: matrix.EventTypes.GroupCallMember,
            content: {
              'memberships': [
                {
                  'call_id': '!r:server',
                  'device_id': device,
                  'expires_ts': DateTime.now()
                      .add(const Duration(minutes: 4))
                      .millisecondsSinceEpoch,
                },
              ],
            },
            senderId: user,
            eventId: '\$refreshed-$device',
            originServerTs: DateTime.now(),
            room: room,
            stateKey: '${device}_$user',
          ),
        );
      }
      final calls = _JoinerCalls(client)..adoptCallIdForTest('!r:server');
      final media = _FakeMedia(
        now: () => DateTime.fromMillisecondsSinceEpoch(1000000500),
      );
      // This account's phone and the other person are both already in the
      // call, so this device is a JOINER: no ring, no placing.
      media.fakeRoster = _FakeRoster(room: media.room, myUserId: client.userID!)
        ..identities = {'${client.userID}:SIBLINGDEV', friend};
      media.fakeRoster!.recompute();
      media.anchorClocksTo((secondsMs: 1000000000, ms: 0));
      final recorded = <Map<String, Object?>>[];
      final session = CallSession.start(
        room: room,
        video: false,
        callService: calls,
        transcribe: (request) async =>
            SpeechToTextResponseModel(results: const []),
        userL1: 'en',
        userL2: 'es',
        analytics: (eventId, uses, language) async {},
        onReleased: (_) {},
        mediaOverride: media,
        captureOverride: CallCaptureService(sink: _NullSink()),
      );
      final memberMap = memberships?.call(room) ?? const {};
      session.timelineEventsOverride = () async => timeline?.call(room) ?? [];
      session.keyClockOverride = CallKeyClock(
        writeCallInProgress: (content) async => recorded.add(content),
        sendClock: (content, txn) async {},
        fetchClockEvents: (key) async => clocks,
        fetchEvent: (id) async => memberMap[id],
        clockArrivals: const Stream.empty(),
        onEpoch: session.call.adoptCallEpoch,
        dmMembers: () => {client.userID!, friendId},
        callId: () => '!r:server',
      );
      await pumpEventQueue();
      return (session: session, recorded: recorded, media: media);
    }

    test('adopts the key its other device recorded, and records it again '
        'for the next one', () async {
      final t = await join(
        record: const CallInProgress(
          callKey: callerMembership,
          callerId: friendId,
          writerDeviceId: 'SIBLINGDEV',
          writerMembershipEventId: r'$sibling-membership',
        ),
        liveDevices: {'@test:fakeServer.notExisting|SIBLINGDEV'},
      );
      expect(t.session.placedCall, isFalse, reason: 'a joiner');
      expect(t.recorded, isNotEmpty);
      expect(t.recorded.last['call_key'], callerMembership);
      expect(t.recorded.last['caller_id'], friendId);
      expect(t.recorded.last['writer_device_id'], 'GHTYAJCE');
      expect(t.recorded.last['writer_membership_event_id'], r'$membership');
      t.session.dispose();
      await pumpEventQueue();
    });

    test('a record whose writer is not in the call falls back to the ring '
        'still in force', () async {
      final t = await join(
        record: const CallInProgress(
          callKey: r'$stale-key',
          callerId: friendId,
          writerDeviceId: 'GONEDEV',
          writerMembershipEventId: r'$gone-membership',
        ),
        // GONEDEV's membership is live but it is not in the SFU; the ring's
        // device is live.
        liveDevices: {
          '@test:fakeServer.notExisting|GONEDEV',
          '$friendId|FRIENDDEV',
        },
        timeline: (room) => [
          matrix.Event(
            type: PangeaEventTypes.callNotification,
            content: {
              'application': {
                'type': 'm.call',
                'notification_type': 'ring',
                'device_id': 'FRIENDDEV',
              },
              'm.relates_to': {
                'rel_type': 'm.reference',
                'event_id': callerMembership,
              },
            },
            eventId: r'$ring',
            senderId: friendId,
            originServerTs: DateTime.now(),
            room: room,
          ),
        ],
      );
      expect(t.recorded.last['call_key'], callerMembership);
      expect(t.recorded.last['caller_id'], friendId);
      t.session.dispose();
      await pumpEventQueue();
    });

    test('with nothing to adopt the joiner has no key, as before', () async {
      final t = await join();
      expect(t.recorded, isEmpty);
      t.session.dispose();
      await pumpEventQueue();
    });

    test('the on-screen clock snaps to the shared epoch through this '
        "device's own anchor", () async {
      final t = await join(
        record: const CallInProgress(
          callKey: callerMembership,
          callerId: friendId,
          writerDeviceId: 'SIBLINGDEV',
          writerMembershipEventId: r'$sibling-membership',
        ),
        liveDevices: {'@test:fakeServer.notExisting|SIBLINGDEV'},
        clocks: [
          matrix.MatrixEvent(
            type: CallClockContent.type,
            content: const CallClockContent(
              callKey: callerMembership,
              epochSfuMs: 999000000,
              writerDeviceId: 'FRIENDDEV',
              writerAnchorId: callerMembership,
            ).toContent(),
            eventId: r'$clock',
            senderId: friendId,
            originServerTs: DateTime.now(),
          ),
        ],
        memberships: (room) => {
          callerMembership: matrix.Event(
            type: matrix.EventTypes.GroupCallMember,
            content: {
              'memberships': [
                {'call_id': '!r:server', 'device_id': 'FRIENDDEV'},
              ],
            },
            eventId: callerMembership,
            senderId: friendId,
            originServerTs: DateTime.now(),
            room: room,
          ),
        },
      );
      await pumpEventQueue();
      // epoch 999000000 on the SFU clock; this device runs 500ms ahead of it.
      expect(
        t.session.callStartedAt,
        DateTime.fromMillisecondsSinceEpoch(999000500),
      );
      t.session.dispose();
      await pumpEventQueue();
    });
  });
}
