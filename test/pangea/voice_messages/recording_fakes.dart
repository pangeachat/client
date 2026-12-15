import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/live_transcript.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_provenance.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_stream_repo.dart';

/// A microphone the test speaks into.
class FakeMicrophone extends RecordPlatform {
  bool isAllowed = true;
  Object? openError;
  bool isPausedByPhone = false;

  /// Holds the microphone closed until completed.
  Completer<void>? opening;

  final StreamController<RecordState> states =
      StreamController<RecordState>.broadcast();
  final List<RecordConfig> configs = [];
  StreamController<Uint8List>? _sound;
  int stopCount = 0;

  bool get isOn => _sound != null;

  void speak([int milliseconds = 100]) => hear(milliseconds, 8000);

  void hear(int milliseconds, int level) {
    final config = configs.last;
    final samples = config.sampleRate * config.numChannels * milliseconds;
    final data = Int16List(samples ~/ 1000)
      ..fillRange(0, samples ~/ 1000, level);
    _sound?.add(data.buffer.asUint8List());
  }

  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<bool> hasPermission(String recorderId) async => isAllowed;

  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    configs.add(config);
    await opening?.future;
    final error = openError;
    if (error != null) throw error;
    return (_sound = StreamController<Uint8List>()).stream;
  }

  @override
  Stream<RecordState> onStateChanged(String recorderId) => states.stream;

  @override
  Future<bool> isPaused(String recorderId) async => isPausedByPhone;

  @override
  Future<void> pause(String recorderId) async {}

  @override
  Future<void> resume(String recorderId) async {}

  @override
  Future<String?> stop(String recorderId) async {
    stopCount++;
    unawaited(_sound?.close());
    _sound = null;
    return null;
  }

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The live transcription server's end of the connection.
class FakeServer extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  final StreamController<dynamic> _incoming =
      StreamController<dynamic>.broadcast();

  /// Its last words, said once it hears the sound is over and before it closes.
  List<String> lastWords = [];
  bool closesOnStop = true;

  @override
  late final FakeServerSink sink = FakeServerSink(_onMessage);

  List<Uint8List> get sounds => sink.sent.whereType<Uint8List>().toList();

  void _say(Map<String, Object> message) {
    if (!_incoming.isClosed) _incoming.add(jsonEncode(message));
  }

  void sayReady() => _say({'type': 'ready', 'wire': 2});

  void sayBackupEngine() =>
      _say({'type': 'provider', 'id': 'soniox', 'degraded': true});

  void partial(String text) => _say({'type': 'partial', 'transcript': text});

  void settle(String text) =>
      _say({'type': 'segment_final', 'transcript': text});

  void hangUp() => unawaited(_incoming.close());

  void _onMessage(dynamic data) {
    if (data is! String || !data.contains('stop')) return;
    lastWords.forEach(settle);
    if (closesOnStop) hangUp();
  }

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  Future<void> get ready async {}

  @override
  String? get protocol => null;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  LiveTranscript transcript({
    Duration connectTimeout = const Duration(seconds: 10),
    Duration finishTimeout = const Duration(seconds: 5),
  }) => LiveTranscript(
    repo: SttStreamRepo(
      wsUrl: 'wss://example.test/stream',
      accessToken: 'token',
      lang: 'es',
      connector: (_, {protocols}) => this,
    ),
    connectTimeout: connectTimeout,
    finishTimeout: finishTimeout,
  );
}

class FakeServerSink implements WebSocketSink {
  FakeServerSink(this.onMessage);

  final void Function(dynamic data) onMessage;
  final List<dynamic> sent = [];
  bool isClosed = false;

  @override
  void add(dynamic data) {
    sent.add(data);
    onMessage(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) => stream.forEach(add);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async =>
      isClosed = true;

  @override
  Future<void> get done async {}
}

class FakeWakelock extends WakelockPlusPlatformInterface
    with MockPlatformInterfaceMixin {
  bool isOn = false;
  bool fails = false;

  @override
  Future<void> toggle({required bool enable}) async {
    if (fails) throw StateError('no wakelock');
    isOn = enable;
  }

  @override
  Future<bool> get enabled async => isOn;
}

/// A message as the chat's send path receives it.
class SentMessage {
  SentMessage(
    this.path,
    this.duration,
    this.waveform,
    this.fileName,
    this.words,
  ) : wav = File(path).readAsBytesSync();

  final String path;
  final int duration;
  final List<int> waveform;
  final String? fileName;
  final StreamingSttSendData? words;
  final Uint8List wav;
}

/// The phone around the recorder: a microphone, a screen lock, files and the
/// answer to whether the microphone was allowed before.
class FakePhone {
  final FakeMicrophone microphone = FakeMicrophone();
  final FakeWakelock wakelock = FakeWakelock();
  final Directory files = Directory.systemTemp.createTempSync('voice_message');
  bool wasAllowed = true;

  final List<SentMessage> sent = [];

  /// Holds each send until completed.
  Completer<void>? sending;
  bool sendFails = false;

  Future<void> setUp() async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    RecordPlatform.instance = microphone;
    wakelockPlusPlatformInstance = wakelock;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => files.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => wasAllowed
          ? PermissionStatus.granted.index
          : PermissionStatus.denied.index,
    );
  }

  Future<void> onSend(
    String path,
    int duration,
    List<int> waveform,
    String? fileName, {
    StreamingSttSendData? streamedTranscript,
  }) async {
    sent.add(
      SentMessage(path, duration, waveform, fileName, streamedTranscript),
    );
    await sending?.future;
    if (sendFails) throw StateError('no connection');
  }

  void tearDown() => files.deleteSync(recursive: true);
}
