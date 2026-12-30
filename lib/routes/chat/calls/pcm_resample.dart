import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;

/// The rate every call recording is uploaded at: speech needs no more, and
/// it is what web and iOS already record. A 48 kHz Android recording is
/// three times its size.
const kCallUploadSampleRate = 16000;

/// The rate a call recording recorded at [recordedRate] is uploaded at:
/// [kCallUploadSampleRate] for a mono recording above it, else as recorded.
/// Only mono is resampled: every call half and bot recording is mono.
int uploadSampleRateFor(int recordedRate, int channels) =>
    channels == 1 && recordedRate > kCallUploadSampleRate
    ? kCallUploadSampleRate
    : recordedRate;

/// Taps at a 48 kHz source: a transition band (about 2.8 kHz) narrow enough
/// to end at the new Nyquist, cheap enough for a whole call. Scaled with the
/// source rate (never fewer), so the band is the same width in hertz at any
/// rate and nothing above the new Nyquist gets through at a higher one.
const _tapsAt48k = 95;

/// 6.9 kHz at 16 kHz: the passband is flat to 6 kHz and the transition band
/// is over by about 8.3 kHz, so almost nothing above the new Nyquist (8 kHz)
/// folds back into the recording (measured: 8.3 kHz is 74 dB down).
const _cutoffFractionOfOutputRate = 0.43;

/// The most filter phases precomputed for a ratio whose output times fall
/// between input samples (44.1 kHz -> 16 kHz needs 160; every usual rate
/// needs at most 320). A stranger ratio computes each output's kernel at its
/// exact offset instead: slower, still exact.
const _maxPhases = 1024;

/// [pcm] (mono PCM16, little-endian) at [toRate], for a recording people
/// listen to: a windowed-sinc low-pass (Blackman, cutoff a fixed fraction of
/// [toRate], so the same frequency in hertz at any source rate) evaluated at
/// each output sample's exact time.
///
/// Not the speech-to-text copy's box filter (recording_transcription.dart),
/// which has a different job and stays as it is until transcription is
/// checked against this one.
///
/// Returned unchanged when [fromRate] is at or below [toRate]. The output has
/// `inputSamples * toRate ~/ fromRate` samples: the same duration to within
/// one output sample. Output sample `j` is the filtered signal at input
/// position `j * fromRate / toRate`. Where that falls between two input
/// samples (44.1 kHz), the filter is the same windowed sinc shifted by the
/// fraction: one precomputed kernel per phase (a polyphase filter). Where it
/// is a whole sample (48 kHz) there is one phase, the unshifted filter.
Uint8List downsamplePcm16MonoForPlayback(
  Uint8List pcm,
  int fromRate, {
  int toRate = kCallUploadSampleRate,
}) {
  if (fromRate <= toRate || toRate <= 0) return pcm;
  final input = ByteData.sublistView(pcm);
  final inLen = pcm.lengthInBytes ~/ 2;
  final outLen = inLen * toRate ~/ fromRate;
  var taps = (_tapsAt48k * fromRate / 48000).ceil();
  if (taps < _tapsAt48k) taps = _tapsAt48k;
  if (taps.isEven) taps++;
  final half = (taps - 1) ~/ 2;
  final fc = _cutoffFractionOfOutputRate * toRate / fromRate;
  // Output times repeat their offset from the input samples every
  // `toRate / gcd` outputs: one kernel per offset.
  final phases = toRate ~/ _gcd(fromRate, toRate);
  final kernels = phases <= _maxPhases
      ? [for (var p = 0; p < phases; p++) _lowPass(fc, taps, p / phases)]
      : null;

  final out = Uint8List(outLen * 2);
  final outView = ByteData.sublistView(out);
  for (var j = 0; j < outLen; j++) {
    final position = j * fromRate;
    final whole = position ~/ toRate;
    final rest = position % toRate;
    // The offset past [whole] is exactly rest / toRate, which is a whole
    // number of 1/phases steps.
    final h = kernels == null
        ? _lowPass(fc, taps, rest / toRate)
        : kernels[rest * phases ~/ toRate];
    var acc = 0.0;
    for (var k = 0; k < taps; k++) {
      final i = whole + k - half;
      if (i < 0 || i >= inLen) continue;
      acc += h[k] * input.getInt16(i * 2, Endian.little);
    }
    final v = acc.round();
    outView.setInt16(
      j * 2,
      v > 32767 ? 32767 : (v < -32768 ? -32768 : v),
      Endian.little,
    );
  }
  return out;
}

int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

/// [downsamplePcm16MonoForPlayback] off the main isolate where there is one
/// to spare: a whole call at 44.1 kHz takes over a second on a desktop and
/// more on a phone, and it runs as the app saves the call. Web records at
/// 16 kHz, so there it returns its input without the work.
Future<Uint8List> downsamplePcm16MonoForUpload(Uint8List pcm, int fromRate) {
  if (fromRate <= kCallUploadSampleRate) return Future.value(pcm);
  if (kIsWeb) {
    return Future.value(downsamplePcm16MonoForPlayback(pcm, fromRate));
  }
  return compute(_downsampleMessage, (pcm, fromRate));
}

Uint8List _downsampleMessage((Uint8List, int) message) =>
    downsamplePcm16MonoForPlayback(message.$1, message.$2);

/// Low-pass FIR taps with cutoff [fc] (cycles per input sample), Blackman
/// windowed, centred [shift] of a sample past the middle tap (0 <= shift <
/// 1), normalised to unit gain at DC.
Float64List _lowPass(double fc, int taps, double shift) {
  final h = Float64List(taps);
  final m = taps - 1;
  var sum = 0.0;
  for (var n = 0; n < taps; n++) {
    final x = n - m / 2 - shift;
    final sinc = x == 0
        ? 2 * fc
        : math.sin(2 * math.pi * fc * x) / (math.pi * x);
    // The window at this tap's distance; for shift 0 the same arithmetic,
    // in the same order, as the unshifted filter always used.
    final at = x + m / 2;
    final w =
        0.42 -
        0.5 * math.cos(2 * math.pi * at / m) +
        0.08 * math.cos(4 * math.pi * at / m);
    h[n] = sinc * w;
    sum += h[n];
  }
  for (var n = 0; n < taps; n++) {
    h[n] /= sum;
  }
  return h;
}
