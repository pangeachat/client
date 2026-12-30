import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_match.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/streaming_stt_session.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_audio_capture.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';
import 'package:fluffychat/routes/chat/recording_waveform.dart';

enum ReadAloudPhase {
  idle,

  /// The mic is being opened: permission asked, the relay connected where the
  /// language streams, the capture started. Nothing is recorded yet, so the
  /// item says so rather than showing a mic that is not listening.
  starting,
  recording,

  /// The mic has stopped and the words are settling, or the recording is
  /// being transcribed.
  finalizing,

  /// A take finished; [ReadAloudRecorder.heard] and [ReadAloudRecorder.lastTake]
  /// describe it.
  done,

  /// No route could transcribe the recording. Never recorded as a miss and
  /// never costs a try: the learner retries or skips.
  failed,

  /// The microphone was refused or is absent.
  micUnavailable,
}

/// What one recording produced.
class ReadAloudTake {
  const ReadAloudTake({
    required this.transcript,
    required this.heard,
    required this.wav,
    required this.duration,
    required this.waveform,
  });

  final String transcript;

  /// Per word of the reference, whether this take was heard saying it.
  final List<bool> heard;
  final Uint8List? wav;
  final Duration duration;
  final List<int>? waveform;
}

/// Transcribe a WAV through the batch route. Returns the words heard (empty
/// when the audio held none), or null when no route could transcribe it.
typedef ReadAloudTranscribe = Future<List<String>?> Function(Uint8List wav);

/// One read-aloud item's microphone: records the learner reading [reference]
/// and says which of its words were heard. Live through the streaming relay
/// where the target language is routed for streaming, so the words settle as
/// they are spoken; otherwise through the batch route, so they fill in together
/// after the recording ends (speaking-practice.instructions.md). Transport-only
/// and widget-free, so it is unit-tested with the
/// streaming session's fakes.
class ReadAloudRecorder extends ChangeNotifier {
  ReadAloudRecorder({
    required this.reference,
    required Future<bool> Function() hasMicPermission,
    required StreamingSttSession Function()? streamingSessionFactory,
    required SttAudioCaptureApi Function() captureFactory,
    required ReadAloudTranscribe transcribe,
    this.maxTries = 3,
  }) : _hasMicPermission = hasMicPermission,
       _streamingSessionFactory = streamingSessionFactory,
       _captureFactory = captureFactory,
       _transcribe = transcribe,
       heard = List<bool>.filled(reference.length, false);

  /// The words the learner reads, in order, as they appear in the sentence.
  final List<String> reference;
  final int maxTries;
  final Future<bool> Function() _hasMicPermission;
  final StreamingSttSession Function()? _streamingSessionFactory;
  final SttAudioCaptureApi Function() _captureFactory;
  final ReadAloudTranscribe _transcribe;

  ReadAloudPhase phase = ReadAloudPhase.idle;

  /// Per word of [reference], whether it has been heard: live while a
  /// streaming recording runs, settled once the take is done.
  List<bool> heard;

  /// The transcript as it settles while a streaming recording runs, shown
  /// under the sentence the way the voice-message recorder shows its live
  /// line; the settled transcript once the take is done. Empty on the batch
  /// route until the take ends.
  String liveTranscript = '';

  /// Every take of the item in the order made, kept so a retry can be set
  /// against the one before it; nothing here is cleared by a new take.
  final List<ReadAloudTake> takes = <ReadAloudTake>[];
  ReadAloudTake? get lastTake => takes.isEmpty ? null : takes.last;
  int triesUsed = 0;

  int get triesLeft => maxTries - triesUsed;
  bool get allHeard => heard.every((h) => h);
  int get unheardCount => heard.where((h) => !h).length;

  StreamingSttSession? _session;
  SttAudioCaptureApi? _capture;
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  bool _disposed = false;

  /// Loudness per frame on the batch route, for the take's waveform bars; the
  /// streaming session keeps its own timeline.
  final List<double> _batchAmplitudes = <double>[];

  /// The loudness of the take being recorded, 0 to 100, for the live bars.
  List<double> get liveAmplitudes =>
      _session?.amplitudeTimeline ?? _batchAmplitudes;

  /// Redraws the live bars while the mic is on, every 100 ms as the chat's
  /// voice-message recorder does; frames arrive faster than is worth drawing.
  Timer? _levelTicker;

  /// Bumped by [start] and [cancel], so a start, stop or relay callback still
  /// in flight when the take was discarded cannot touch the next one.
  int _generation = 0;

  bool _stale(int generation) => _disposed || generation != _generation;

  Future<void> start() async {
    if (phase == ReadAloudPhase.starting ||
        phase == ReadAloudPhase.recording ||
        phase == ReadAloudPhase.finalizing) {
      return;
    }
    final generation = ++_generation;
    heard = List<bool>.filled(reference.length, false);
    liveTranscript = '';
    _batchAmplitudes.clear();
    phase = ReadAloudPhase.starting;
    notifyListeners();

    if (!await _hasMicPermission()) {
      if (!_stale(generation)) _setPhase(ReadAloudPhase.micUnavailable);
      return;
    }
    if (_stale(generation)) return;

    final factory = _streamingSessionFactory;
    if (factory != null) {
      final session = factory();
      session.onUpdate = () {
        if (!_stale(generation)) _onLive(session.liveTranscript);
      };
      session.onMaxDuration = () {
        if (!_stale(generation)) unawaited(stop());
      };
      session.onFatalError = () {
        if (!_stale(generation)) _setPhase(ReadAloudPhase.failed);
      };
      // The relay died after the mic was live: the session has stopped the
      // mic and kept the audio, so the batch route judges this take.
      session.onStreamDegradeToBatch = (retained) {
        if (_stale(generation)) return;
        unawaited(
          _finishFromBatch(
            session.lastWav,
            retained.duration,
            session.amplitudeTimeline,
            generation,
          ),
        );
      };
      bool opened;
      try {
        opened = await session.start();
      } catch (e, s) {
        // [StreamingSttSession.start] promises never to throw, so a throw is
        // a fault worth seeing. The take still records on the batch route.
        unawaited(
          ErrorHandler.logErrorOnce(
            key: 'read_aloud_streaming_start_threw',
            e: e,
            s: s,
            data: {},
          ),
        );
        opened = false;
      }
      if (_stale(generation)) {
        await session.teardown();
        return;
      }
      if (opened) {
        _session = session;
        _setPhase(ReadAloudPhase.recording);
        return;
      }
      // Not routed for streaming, or the relay refused: record for the batch
      // route instead.
      await session.teardown();
    }

    final capture = _captureFactory();
    bool ok;
    try {
      ok = await capture.start(
        (frame) {
          _pcm.add(frame);
          _batchAmplitudes.add(pcm16FrameAmplitude(frame));
        },
        onError: (Object e) {
          // A device fault, nothing in code to fix: once a session is enough.
          unawaited(
            ErrorHandler.logErrorOnce(
              key: 'read_aloud_capture_stream_error',
              e: e,
              data: {},
              level: SentryLevel.warning,
            ),
          );
          _setPhase(ReadAloudPhase.failed);
        },
      );
    } catch (e, s) {
      // A refused permission returns false; a throw is the recorder failing
      // to open the mic. The learner sees the mic as unavailable either way.
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'read_aloud_capture_start_threw',
          e: e,
          s: s,
          data: {},
          level: SentryLevel.warning,
        ),
      );
      ok = false;
    }
    if (_stale(generation)) {
      await capture.dispose();
      return;
    }
    if (!ok) {
      await capture.dispose();
      _setPhase(ReadAloudPhase.micUnavailable);
      return;
    }
    _capture = capture;
    _setPhase(ReadAloudPhase.recording);
  }

  /// Discard the recording in progress without judging it or spending a
  /// take: the mic closes, the words reset, and the item is idle again.
  Future<void> cancel() async {
    if (phase != ReadAloudPhase.starting && phase != ReadAloudPhase.recording) {
      return;
    }
    _generation++;
    final session = _session;
    _session = null;
    final capture = _capture;
    _capture = null;
    _pcm.clear();
    _batchAmplitudes.clear();
    heard = List<bool>.filled(reference.length, false);
    liveTranscript = '';
    _setPhase(ReadAloudPhase.idle);
    if (session != null) await session.teardown();
    if (capture != null) await capture.dispose();
  }

  /// Start over: discard the recording in progress and begin a fresh one.
  Future<void> restart() async {
    await cancel();
    if (_disposed) return;
    await start();
  }

  /// End the take. The streaming path judges the settled final; the batch
  /// path sends the WAV for transcription first.
  Future<void> stop() async {
    if (phase != ReadAloudPhase.recording) return;
    final generation = _generation;
    _setPhase(ReadAloudPhase.finalizing);

    final session = _session;
    if (session != null) {
      _session = null;
      final result = await session.stopAndSynthesize();
      final wav = session.lastWav;
      final amplitudes = List<double>.from(session.amplitudeTimeline);
      await session.teardown();
      if (_stale(generation)) return;
      if (result == null) {
        _setPhase(ReadAloudPhase.failed);
        return;
      }
      _finish(
        spokenWords(result.transcript),
        result.transcript,
        wav,
        result.duration,
        _waveformFromAmplitudes(amplitudes),
      );
      return;
    }

    final capture = _capture;
    _capture = null;
    if (capture == null) {
      _setPhase(ReadAloudPhase.failed);
      return;
    }
    await capture.stop();
    await capture.dispose();
    if (_stale(generation)) return;
    final wav = pcm16ToWav(_pcm.takeBytes());
    // PCM16 mono at 16 kHz is 32 bytes per millisecond.
    final duration = Duration(milliseconds: (wav.length - 44) ~/ 32);
    await _finishFromBatch(
      wav,
      duration,
      List<double>.of(_batchAmplitudes),
      generation,
    );
  }

  Future<void> _finishFromBatch(
    Uint8List? wav,
    Duration duration,
    List<double> amplitudes,
    int generation,
  ) async {
    if (wav == null) {
      _setPhase(ReadAloudPhase.failed);
      return;
    }
    final words = await _transcribe(wav);
    if (_stale(generation)) return;
    if (words == null) {
      _setPhase(ReadAloudPhase.failed);
      return;
    }
    _finish(
      words,
      words.join(' '),
      wav,
      duration,
      _waveformFromAmplitudes(amplitudes),
    );
  }

  void _finish(
    List<String> words,
    String transcript,
    Uint8List? wav,
    Duration duration,
    List<int>? waveform,
  ) {
    heard = readAloudHeard(reference, words);
    liveTranscript = transcript;
    takes.add(
      ReadAloudTake(
        transcript: transcript,
        heard: heard,
        wav: wav,
        duration: duration,
        waveform: waveform,
      ),
    );
    triesUsed++;
    _setPhase(ReadAloudPhase.done);
  }

  void _onLive(String transcript) {
    if (phase != ReadAloudPhase.recording) return;
    liveTranscript = transcript;
    heard = readAloudHeard(reference, spokenWords(transcript));
    notifyListeners();
    // Every word settled: the take is complete without a second tap.
    if (allHeard) unawaited(stop());
  }

  void _setPhase(ReadAloudPhase next) {
    if (_disposed) return;
    phase = next;
    _levelTicker?.cancel();
    _levelTicker = next == ReadAloudPhase.recording
        ? Timer.periodic(const Duration(milliseconds: 100), (_) {
            if (!_disposed) notifyListeners();
          })
        : null;
    notifyListeners();
  }

  List<int>? _waveformFromAmplitudes(List<double> amps) =>
      amps.isEmpty ? null : RecordingWaveform.fromAmplitudes(amps);

  @override
  void dispose() {
    _disposed = true;
    _levelTicker?.cancel();
    final session = _session;
    _session = null;
    if (session != null) unawaited(session.teardown());
    final capture = _capture;
    _capture = null;
    if (capture != null) unawaited(capture.dispose());
    super.dispose();
  }
}

/// The streaming relay URL for a read-aloud item: tagged `source=practice`,
/// so practice minutes are metered apart from voice messages against the
/// same cap, and carrying the sentence as the relay's `expected_text` hint
/// (streaming-stt.instructions.md), which each streaming provider takes as
/// context for recognition. No hint when [expectedText] is null.
String readAloudRelayUrl(String wsUrl, {required String? expectedText}) {
  final uri = Uri.parse(wsUrl);
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParameters,
          'source': 'practice',
          'expected_text': ?expectedText,
        },
      )
      .toString();
}
