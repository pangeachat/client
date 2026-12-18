import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:livekit_client/livekit_client.dart' show AudioTrack;
import 'package:matrix/matrix.dart' show Logs;

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merge.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_tap.dart';
import 'package:fluffychat/routes/chat/calls/pcm_resample.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';

/// The two voices of a bot call merged into one WAV.
class BotCallRecordingResult {
  /// The file as uploaded: Ogg Opus, or the WAV when the codec failed.
  final Uint8List wav;

  /// [wav]'s media type: `audio/ogg` or `audio/wav`.
  final String mimetype;
  final int durationMs;
  final int sampleRate;

  /// Where the file starts, on [BotCallRecording.nowMs]'s clock: the first
  /// sample either voice delivered (the merge aligns on the earliest start).
  final int startMs;

  const BotCallRecordingResult({
    required this.wav,
    this.mimetype = kCallAudioWavMimetype,
    required this.durationMs,
    required this.sampleRate,
    this.startMs = 0,
  });
}

/// Records both voices of a bot call into one file (PHASE3-DESIGN section 4,
/// "Recording"): the learner through the same tap a DM call records with,
/// the bot's voice through the WebRTC renderer on its track. Each voice is
/// kept as PCM placed on this device's clock at its first sample; at the end
/// the two go through the existing [mergeCallAudio] into one mono WAV.
class BotCallRecording {
  /// Longer than any bot call, so the cap never cuts a recording short.
  static const maxDuration = Duration(minutes: 6);

  static const sampleRate = 16000;

  final CallAudioTap learnerTap;
  final CallAudioTap botTap;
  final int Function() _nowMs;

  /// Encodes the file for upload ([encodeCallAudioOpus] in the app); null
  /// keeps the WAV.
  final CallAudioEncoder? encodeAudio;

  BotCallRecording({
    CallAudioTap? learnerTap,
    CallAudioTap? botTap,
    int Function()? nowMs,
    this.encodeAudio,
  }) : learnerTap =
           learnerTap ??
           defaultCallAudioTap(sampleRate: sampleRate, channels: 1),
       botTap =
           botTap ??
           const TrackRendererTap(sampleRate: sampleRate, channels: 1),
       _nowMs = nowMs ?? _monotonicMs;

  /// The recording's clock, for stamping what was said at a place in it.
  int nowMs() => _nowMs();

  /// A clock that never jumps when the device's time is corrected, so the two
  /// voices keep their true distance.
  static final Stopwatch _clock = Stopwatch()..start();
  static int _monotonicMs() => _clock.elapsedMilliseconds;

  final _Voice _learner = _Voice('learner');
  final _Voice _bot = _Voice('bot');
  bool _stopped = false;

  /// Starts recording the learner from [track].
  Future<void> recordLearner(AudioTrack track) =>
      _open(_learner, learnerTap, track);

  /// Starts recording the bot's voice from [track].
  Future<void> recordBot(AudioTrack track) => _open(_bot, botTap, track);

  /// One attach per voice; [stop] waits for one still opening.
  Future<void> _open(_Voice voice, CallAudioTap tap, AudioTrack track) {
    if (_stopped) return Future.value();
    return voice.opening ??= _attach(voice, tap, track);
  }

  Future<void> _attach(_Voice voice, CallAudioTap tap, AudioTrack track) async {
    try {
      final detach = await tap.open(
        track,
        (samples, rate, channels, {droppedMs = 0}) =>
            voice.add(samples, rate, channels, _nowMs(), droppedMs: droppedMs),
        onDead: () =>
            Logs().w('The ${voice.name} recording tap delivered nothing'),
      );
      if (detach == null) {
        Logs().w('No tap to record the ${voice.name} from on this device');
        return;
      }
      if (_stopped) {
        await detach();
        return;
      }
      voice.detach = detach;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'voice': voice.name});
      // A failed attach says nothing about the next one: it may be tried
      // again.
      voice.opening = null;
    }
  }

  /// Stops both voices and merges what was heard into one WAV; null when
  /// neither voice delivered anything.
  Future<BotCallRecordingResult?> stop() => _stopping ??= _stop();
  Future<BotCallRecordingResult?>? _stopping;

  Future<BotCallRecordingResult?> _stop() async {
    _stopped = true;
    for (final voice in [_learner, _bot]) {
      // An attach still opening is waited out, so its audio is not cut off
      // and its tap is released; but never for ever: one that lands later
      // sees the stop and releases its own tap.
      final opening = voice.opening;
      if (opening != null) await _bounded(opening, '${voice.name} attach');
    }
    for (final voice in [_learner, _bot]) {
      final detach = voice.detach;
      voice.detach = null;
      if (detach == null) continue;
      await _bounded(Future.sync(detach), '${voice.name} detach');
    }
    // Nothing a tap still delivers is placed after the stop.
    for (final voice in [_learner, _bot]) {
      voice.close();
    }
    final sources = [
      for (final voice in [_learner, _bot]) ?voice.source,
    ];
    if (sources.isEmpty) return null;
    final merged = mergeCallAudio(
      CallAudioMergeRequest(
        sources: sources,
        expectedUsers: 2,
        maxDurationMs: maxDuration.inMilliseconds,
      ),
    );
    if (merged.durationMs <= 0) return null;
    final starts = [for (final source in sources) ?source.fileStartSfuMs];
    // Uploaded at 16 kHz, as every call recording is: the mix is at the
    // highest rate it was given (48 kHz from an Android microphone). The
    // merge emits a canonical 44-byte header (pcm16ToWav), then the samples.
    // Then encoded as Ogg Opus, or kept as the WAV when the codec fails.
    final uploadRate = uploadSampleRateFor(merged.sampleRate, merged.channels);
    final samples = Uint8List.sublistView(merged.wav, 44);
    final upload = await callAudioForUpload(
      uploadRate == merged.sampleRate
          ? samples
          : await downsamplePcm16MonoForUpload(samples, merged.sampleRate),
      sampleRate: uploadRate,
      channels: merged.channels,
      encode: encodeAudio,
    );
    return BotCallRecordingResult(
      wav: upload.bytes,
      mimetype: upload.mimetype,
      durationMs: merged.durationMs,
      sampleRate: uploadRate,
      startMs: starts.isEmpty ? 0 : starts.reduce(min),
    );
  }
}

/// How long [BotCallRecording.stop] waits on one platform step (an attach
/// still opening, a detach) before going on without it, so a wedged tap
/// cannot keep the recording, and with it the finish, waiting for ever.
const _platformStepBound = Duration(seconds: 5);

Future<void> _bounded(Future<void> step, String name) async {
  try {
    await step.timeout(_platformStepBound);
  } catch (e, s) {
    // A timeout or a failure: reported, and the stop goes on without it.
    ErrorHandler.logError(e: e, s: s, data: {'step': name});
  }
}

/// One voice: mono PCM16 at one rate, placed at the moment its first sample
/// was heard on this device's clock.
class _Voice {
  final String name;
  _Voice(this.name);

  DetachTap? detach;
  Future<void>? opening;
  int? startMs;
  int? rate;

  /// Copies every frame it is given: a tap may reuse its buffers.
  final BytesBuilder _pcm = BytesBuilder();

  /// Set at the first change of rate: from then on this voice records
  /// nothing more, so nothing later is placed at the wrong time.
  bool _closed = false;

  void close() => _closed = true;

  void add(
    Int16List samples,
    int sampleRate,
    int channels,
    int nowMs, {
    int droppedMs = 0,
  }) {
    if (_closed || samples.isEmpty || sampleRate <= 0 || channels <= 0) return;
    final mono = channels == 1 ? samples : _downmix(samples, channels);
    final known = rate;
    if (known != null && known != sampleRate) {
      // One file holds one rate; a voice whose rate changed keeps what it
      // had, and says so.
      Logs().w('The $name recording changed rate; later audio is left out');
      _closed = true;
      return;
    }
    if (known == null) {
      rate = sampleRate;
      // The frame was heard as it ended: its first sample is earlier by its
      // own length.
      startMs = nowMs - (mono.length * 1000 ~/ sampleRate);
    }
    if (known != null && droppedMs > 0) {
      // Audio the tap knew it lost sits before these samples: kept as
      // silence, so what follows stays at its own time.
      _pcm.add(Uint8List(droppedMs * sampleRate ~/ 1000 * 2));
    }
    _pcm.add(mono.buffer.asUint8List(mono.offsetInBytes, mono.lengthInBytes));
  }

  static Int16List _downmix(Int16List samples, int channels) {
    final out = Int16List(samples.length ~/ channels);
    for (var i = 0; i < out.length; i++) {
      var sum = 0;
      for (var c = 0; c < channels; c++) {
        sum += samples[i * channels + c];
      }
      out[i] = sum ~/ channels;
    }
    return out;
  }

  CallAudioMergeSource? get source {
    final at = startMs;
    final r = rate;
    if (at == null || r == null || _pcm.isEmpty) return null;
    return CallAudioMergeSource(
      wav: pcm16ToWav(_pcm.toBytes(), sampleRate: r),
      fileStartSfuMs: at,
      senderId: name,
    );
  }
}
