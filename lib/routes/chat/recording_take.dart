import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:record/record.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/streaming_stt_session.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';

import 'package:fluffychat/routes/chat/recording_browser_microphone_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/routes/chat/recording_browser_microphone_web.dart';

/// Why a recording ended before the learner ended it.
enum RecordingEnd {
  /// It reached the longest a voice message can be.
  limit,

  /// A phone call or another app took the microphone.
  interrupted,

  /// The microphone stopped giving sound.
  microphoneStopped,
}

/// One recording: opens the microphone, keeps the sound, and says when it ends
/// by itself. What was kept survives the end, until [close].
class RecordingTake {
  RecordingTake({required this.config, this.limit = const Duration(minutes: 5)})
    : assert(config.encoder == AudioEncoder.pcm16bits);

  /// How long to wait for the first sound. A wireless headset needs a moment
  /// to switch to its microphone.
  static const Duration _firstSoundTimeout = Duration(seconds: 5);

  /// How long an allowed microphone may take to start in a browser.
  static const Duration _startTimeout = Duration(seconds: 5);

  /// How long without sound means the microphone died. No platform reports it,
  /// and a working microphone sends sound even in a silent room.
  static const Duration _stallTimeout = Duration(seconds: 2);

  static const Duration _stopTimeout = Duration(seconds: 2);

  final RecordConfig config;

  /// The longest a recording can be.
  final Duration limit;

  /// Fired once, when the first sound is kept.
  VoidCallback? onStarted;

  /// Fired with each piece of sound kept.
  ValueChanged<Uint8List>? onSound;

  /// Fired once, if the recording ends by itself.
  ValueChanged<RecordingEnd>? onEnded;

  final AudioRecorder _recorder = AudioRecorder();
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  final List<StreamSubscription<void>> _subscriptions =
      <StreamSubscription<void>>[];
  Timer? _stallTimer;
  Future<bool>? _opening;
  Future<void>? _stopping;
  bool _isPaused = false;

  /// How loud each piece of the sound was, 0 to 100.
  final List<double> amplitudes = <double>[];

  int get _bytesPerSecond => config.sampleRate * config.numChannels * 2;

  Duration get duration => Duration(
    microseconds:
        _pcm.length * Duration.microsecondsPerSecond ~/ _bytesPerSecond,
  );

  /// Whether anything louder than silence was recorded.
  bool get isAudible => amplitudes.any((amplitude) => amplitude > 1);

  bool get isPaused => _isPaused;

  bool get _hasSound => _pcm.isNotEmpty;

  /// Opens the microphone. False when the learner refuses it; throws when it
  /// can't open for another reason.
  /// [isAllowed] says that the learner already allowed the microphone.
  Future<bool> open({bool isAllowed = false}) => _opening ??= _open(isAllowed);

  Future<bool> _open(bool isAllowed) async {
    if (!kIsWeb && !await _recorder.hasPermission()) return false;
    if (_stopping != null) return false;
    final Stream<Uint8List> sound;
    try {
      sound = kIsWeb
          ? await _startInBrowser(isAllowed)
          : await _recorder.startStream(config);
    } catch (e) {
      // silent-ok: the learner refused the microphone, which is an answer.
      if (kIsWeb && '$e'.contains('NotAllowedError')) return false;
      rethrow;
    }
    if (_stopping != null) return false;
    _subscriptions.addAll([
      sound.listen(_onData),
      _recorder.onStateChanged().listen(_onState, onError: _onStateError),
    ]);
    _expectSoundWithin(_firstSoundTimeout);
    return true;
  }

  /// Asks the browser first unless it already said yes, because the recorder
  /// never answers after a refusal. Open meanwhile, so it asks only once.
  Future<Stream<Uint8List>> _startInBrowser(bool isAllowed) async {
    final asked = isAllowed ? null : await BrowserMicrophone.open();
    try {
      return await _recorder.startStream(config).timeout(_startTimeout);
    } finally {
      asked?.close();
    }
  }

  void _onData(Uint8List data) {
    final room = limit.inSeconds * _bytesPerSecond - _pcm.length;
    if (room <= 0) return;
    final kept = Uint8List.sublistView(data, 0, math.min(room, data.length));
    final isFirst = !_hasSound;
    _pcm.add(kept);
    amplitudes.add(pcm16FrameAmplitude(kept));
    if (_stopping == null && !_isPaused) _expectSoundWithin(_stallTimeout);
    if (isFirst) onStarted?.call();
    onSound?.call(kept);
    if (kept.length == room) _endByItself(RecordingEnd.limit);
  }

  void _expectSoundWithin(Duration timeout) {
    _stallTimer?.cancel();
    _stallTimer = Timer(
      timeout,
      () => _endByItself(RecordingEnd.microphoneStopped),
    );
  }

  /// The phone pauses a recorder when a call or another app takes the
  /// microphone. Our own pause reports the same state, sometimes late.
  Future<void> _onState(RecordState state) async {
    if (_stopping != null) return;
    if (state == RecordState.stop) {
      _endByItself(RecordingEnd.microphoneStopped);
    } else if (state == RecordState.pause && !_isPaused) {
      if (await _recorder.isPaused() && !_isPaused) interrupt();
    }
  }

  void _onStateError(Object error, StackTrace stackTrace) {
    _log(error, stackTrace);
    _endByItself(RecordingEnd.microphoneStopped);
  }

  /// Ends the recording because something else took the microphone.
  void interrupt() => _endByItself(RecordingEnd.interrupted);

  void _endByItself(RecordingEnd end) {
    if (_stopping != null) return;
    unawaited(stop());
    onEnded?.call(end);
  }

  Future<void> pause() async {
    _isPaused = true;
    _stallTimer?.cancel();
    await _recorder.pause();
  }

  Future<void> resume() async {
    await _recorder.resume();
    _isPaused = false;
    if (_stopping == null) _expectSoundWithin(_firstSoundTimeout);
  }

  /// Turns the microphone off. The recorder hands over its last sound while it
  /// stops, so that is kept too. Safe to call twice.
  Future<void> stop() => _stopping ??= _stop();

  Future<void> _stop() async {
    _stallTimer?.cancel();
    // silent-ok: whoever called open() gets this error.
    await _opening?.catchError((_) => false);
    await _orLog(_recorder.stop().timeout(_stopTimeout));
    await Future.wait(_subscriptions.map((sub) => sub.cancel()));
    await _orLog(_recorder.dispose().timeout(_stopTimeout));
  }

  /// A microphone that won't turn off must not cost the learner the recording.
  Future<void> _orLog(Future<void> turningOff) async {
    try {
      await turningOff;
    } catch (e, s) {
      _log(e, s);
    }
  }

  void _log(Object error, StackTrace stackTrace) => ErrorHandler.logError(
    e: error,
    s: stackTrace,
    data: {'recordedMs': duration.inMilliseconds},
  );

  /// The recording as a WAV file's bytes, once [stop] has finished.
  Uint8List toWav() => pcm16ToWav(
    _pcm.toBytes(),
    sampleRate: config.sampleRate,
    channels: config.numChannels,
  );

  /// Turns the microphone off and drops the sound.
  Future<void> close() async {
    onStarted = null;
    onSound = null;
    onEnded = null;
    await stop();
    _pcm.clear();
    amplitudes.clear();
  }
}
