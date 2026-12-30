import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart' as matrix;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_capture.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_roster.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_upload_gate.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/calls/transcript_assembly.dart';
import 'package:fluffychat/routes/chat/calls/transcript_segments.dart';
import 'package:fluffychat/routes/chat/calls/transcript_view.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';

/// The session's own writer puts the device's reason on the half it publishes:
/// the capture's facts, read at publish time, reach the room and the dialog.
/// Fixtures are a trimmed copy of `call_session_test.dart`'s.

class _Calls extends CallService {
  _Calls(super.client);

  @override
  DateTime? membershipWrittenAt(matrix.Room room, String eventId) => null;
  @override
  Stream<matrix.Event> ringsIn(matrix.Room room) => const Stream.empty();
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
  Future<bool> retract() async => true;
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

class _Roster extends CallRoster {
  _Roster({required super.room, required super.myUserId});

  @override
  RosterRead get read => const RosterRead(remotes: []);
  @override
  bool get roomConnected => true;
}

class _Media extends CallMedia {
  @override
  Future<void> connect(CallToken grant, {required bool video}) async {}
  @override
  lk.AudioTrack? get publishedAudio => null;
  @override
  CallRoster roster({
    required String myUserId,
    MetadataGrant metadataGrant = MetadataGrant.unknown,
  }) => _Roster(room: room, myUserId: myUserId);
  @override
  Future<bool> setMicrophoneEnabled(bool on) async => true;
  @override
  Future<bool> setCameraEnabled(bool on) async => on;
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> dispose() async {}
}

class _Room extends matrix.Room {
  _Room({required super.id, required super.client});

  final transcriptHalves = <Map<String, dynamic>>[];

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
    if (type == CallTranscriptContent.relType) transcriptHalves.add(content);
    return '\$sent';
  }
}

class _NullSink implements CallAudioSink {
  @override
  Future<void> deliver(PcmChunk chunk, {Duration? within}) async {}
  @override
  void discarded(PcmChunk chunk) {}
  @override
  Future<bool> close() async => true;
}

/// A capture whose two facts the test states, and may change later.
class _Capture extends CallCaptureService {
  bool tapWorks;
  bool carried;

  _Capture({required this.tapWorks, required this.carried})
    : super(sink: _NullSink());

  @override
  bool get canCapture => tapWorks;
  @override
  bool get wasCarryingBeforeLastStop => carried;
}

Future<matrix.Client> _client() async {
  final client = matrix.Client(
    'call-session-half-reason-test',
    httpClient: matrix.FakeMatrixApi(),
    database: await matrix.MatrixSdkDatabase.init(
      'call-session-half-reason-test',
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    ),
  );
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
  late L10n l10n;
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('call_session_reason');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    await GetStorage.init('env_override');
    l10n = await L10n.delegate.load(const Locale('en'));
  });
  setUp(CallUploadGate.resetShared);

  /// Publishes this device's half through the session's real writer and
  /// reads it back as the dialog does. The capture starts with the opposite
  /// facts and is set to [tapWorks] and [carried] only after the session is
  /// built, so a writer that cached them at the start publishes the wrong
  /// reason.
  Future<(CallHalfReason?, HalfState, String)> publishedHalf({
    required bool tapWorks,
    required bool carried,
    List<TranscriptSegment> segments = const [],
  }) async {
    final client = await _client();
    final room = _Room(id: '!r:server', client: client);
    final capture = _Capture(tapWorks: !tapWorks, carried: !carried);
    final session = CallSession.start(
      room: room,
      video: false,
      callService: _Calls(client),
      transcribe: (request) async =>
          SpeechToTextResponseModel(results: const []),
      userL1: 'en',
      userL2: 'es',
      analytics: (eventId, uses, language) async {},
      onReleased: (_) {},
      mediaOverride: _Media(),
      captureOverride: capture,
    );
    await pumpEventQueue();
    capture
      ..tapWorks = tapWorks
      ..carried = carried;
    session.halfAnsweredForTest = true;
    await session.transcriptPublisher!(
      callKey: r'$anchor:server',
      segments: segments,
      chunksCaptured: segments.isEmpty ? 0 : 1,
      chunksTranscribed: segments.isEmpty ? 0 : 1,
      chunksLost: 0,
      chunksRefusedUnsubscribed: 0,
      chunksSuppressed: 0,
      captureRefused: false,
      drainComplete: true,
    );
    final content = CallTranscriptContent.fromJson(
      room.transcriptHalves.single,
    )!;
    final half = assembleTranscript(
      candidates: [
        TranscriptCandidate(
          senderId: client.userID!,
          originServerTs: 1000,
          segments: content.segments,
          accounting: content.accounting,
          deviceId: content.deviceId,
        ),
      ],
      expectedSenders: [client.userID!],
    ).halves.single;
    return (
      content.accounting.reason,
      half.state,
      half.segments.isEmpty
          ? emptyHalfNote(half, 'Ana', l10n)
          : partialHalfNote(half, 'Ana', l10n),
    );
  }

  test('a device whose tap failed publishes tap_failed, and the dialog says '
      'so', () async {
    final (reason, state, note) = await publishedHalf(
      tapWorks: false,
      carried: true,
    );
    expect(reason, CallHalfReason.tapFailed);
    expect(state, HalfState.incomplete);
    expect(note, l10n.callTranscriptReasonTapFailed('Ana'));
  });

  test('a tap that failed after some words were heard keeps the words and '
      'says the rest is missing', () async {
    final (reason, state, note) = await publishedHalf(
      tapWorks: false,
      carried: true,
      segments: const [TranscriptSegment('hola')],
    );
    expect(reason, CallHalfReason.tapFailed);
    expect(state, HalfState.incomplete);
    expect(note, l10n.callTranscriptReasonTapFailedPartial('Ana'));
  });

  test('a device that was not carrying publishes not_carrier, and the dialog '
      'says so', () async {
    final (reason, _, note) = await publishedHalf(
      tapWorks: true,
      carried: false,
    );
    expect(reason, CallHalfReason.notCarrier);
    expect(note, l10n.callTranscriptReasonNotCarrier('Ana'));
  });

  test('a device that recorded normally states no reason', () async {
    final (reason, _, note) = await publishedHalf(
      tapWorks: true,
      carried: true,
    );
    expect(reason, isNull);
    expect(note, l10n.callTranscriptSaidNothing('Ana'));
  });
}
