import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/pcm_resample.dart';

/// [seconds] of a [hz] sine at [rate], amplitude 10000, as PCM16 bytes.
Uint8List _sine(double hz, int rate, {double seconds = 1}) {
  final n = (rate * seconds).round();
  final b = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    b.setInt16(
      i * 2,
      (10000 * math.sin(2 * math.pi * hz * i / rate)).round(),
      Endian.little,
    );
  }
  return b.buffer.asUint8List();
}

/// RMS of [pcm], skipping [edge] samples at each end (the filter's run-in).
double _rms(Uint8List pcm, {int edge = 64}) {
  final v = ByteData.sublistView(pcm);
  final n = pcm.length ~/ 2;
  var sum = 0.0;
  for (var i = edge; i < n - edge; i++) {
    final s = v.getInt16(i * 2, Endian.little).toDouble();
    sum += s * s;
  }
  return math.sqrt(sum / (n - 2 * edge));
}

double _db(double ratio) => 20 * math.log(ratio) / math.ln10;

void main() {
  test('48 kHz comes out at 16 kHz with a third of the samples', () {
    final pcm = _sine(1000, 48000);
    final out = downsamplePcm16MonoForPlayback(pcm, 48000);
    expect(out.length, pcm.length ~/ 3);
    expect(uploadSampleRateFor(48000, 1), 16000);
  });

  test('a speech-band tone keeps its level; a tone above the new Nyquist '
      'is filtered out', () {
    final low = _sine(1000, 48000);
    final lowOut = downsamplePcm16MonoForPlayback(low, 48000);
    expect(_db(_rms(lowOut, edge: 32) / _rms(low)).abs(), lessThan(0.5));

    final mid = _sine(4000, 48000);
    final midOut = downsamplePcm16MonoForPlayback(mid, 48000);
    expect(_db(_rms(midOut, edge: 32) / _rms(mid)).abs(), lessThan(0.5));

    // Just above the new 8 kHz Nyquist, and well above it.
    for (final hz in [8500.0, 10000.0]) {
      final high = _sine(hz, 48000);
      final highOut = downsamplePcm16MonoForPlayback(high, 48000);
      expect(
        _db(_rms(highOut, edge: 32) / _rms(high)),
        lessThan(-40),
        reason: '$hz Hz must not fold back into the recording',
      );
    }
  });

  // Some phones run at 44.1 kHz: no whole input sample sits at most output
  // times, so each output is the filtered signal at its exact time.
  test('44.1 kHz comes out at 16 kHz on time, at level, and filtered', () {
    const rate = 44100;
    final pcm = _sine(1000, rate);
    final out = downsamplePcm16MonoForPlayback(pcm, rate);
    final n = pcm.length ~/ 2;
    expect(out.length ~/ 2, n * 16000 ~/ rate, reason: 'floor(n * 16k / rate)');

    // Against the ideal 1 kHz sine at 16 kHz, sample by sample: what is
    // left over is at least 40 dB below the tone (taking the nearest input
    // sample instead leaves timing jitter about 25 dB below it).
    final v = ByteData.sublistView(out);
    final len = out.length ~/ 2;
    var err = 0.0;
    var sig = 0.0;
    for (var j = 48; j < len - 48; j++) {
      final ideal = 10000 * math.sin(2 * math.pi * 1000 * j / 16000);
      final got = v.getInt16(j * 2, Endian.little);
      err += (got - ideal) * (got - ideal);
      sig += ideal * ideal;
    }
    expect(_db(math.sqrt(err / sig)), lessThan(-40));
    expect(_db(_rms(out, edge: 48) / _rms(pcm)).abs(), lessThan(0.5));

    final high = _sine(10000, rate);
    expect(
      _db(
        _rms(downsamplePcm16MonoForPlayback(high, rate), edge: 48) / _rms(high),
      ),
      lessThan(-40),
    );
  });

  // Other rates: just above 16 kHz the output times fall far between input
  // samples, and well above 48 kHz the filter must stay as sharp in hertz.
  test('22.05 kHz keeps the speech band; 96 kHz still filters above 8 kHz', () {
    for (final hz in [1000.0, 6000.0]) {
      final pcm = _sine(hz, 22050);
      final out = downsamplePcm16MonoForPlayback(pcm, 22050);
      expect(
        _db(_rms(out, edge: 48) / _rms(pcm)).abs(),
        lessThan(0.5),
        reason: '$hz Hz at 22.05 kHz',
      );
    }
    for (final hz in [8500.0, 10000.0]) {
      final pcm = _sine(hz, 96000);
      final out = downsamplePcm16MonoForPlayback(pcm, 96000);
      expect(
        _db(_rms(out, edge: 96) / _rms(pcm)),
        lessThan(-40),
        reason: '$hz Hz at 96 kHz',
      );
    }
  });

  test('16 kHz and below, and anything not mono, pass through untouched', () {
    final pcm = _sine(1000, 16000);
    expect(identical(downsamplePcm16MonoForPlayback(pcm, 16000), pcm), isTrue);
    expect(identical(downsamplePcm16MonoForPlayback(pcm, 8000), pcm), isTrue);
    expect(uploadSampleRateFor(16000, 1), 16000);
    expect(uploadSampleRateFor(48000, 2), 48000);
  });
}
