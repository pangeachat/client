import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;

import 'package:fluffychat/features/bot_call/bot_call_recording.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_tap.dart';

/// Both voices of a bot call land in one merged WAV, each at the moment it
/// was heard (PHASE3-DESIGN section 6, K4).
class _Tap implements CallAudioTap {
  CallAudioFrames? frames;

  @override
  Future<DetachTap?> open(
    AudioTrack track,
    CallAudioFrames onFrames, {
    required TapDied onDead,
  }) async {
    frames = onFrames;
    return () {};
  }
}

class _Track extends Fake implements AudioTrack {}

void main() {
  test(
    'the learner and the bot land in one WAV at their own offsets',
    () async {
      final learnerTap = _Tap();
      final botTap = _Tap();
      var now = 0;
      final recording = BotCallRecording(
        learnerTap: learnerTap,
        botTap: botTap,
        nowMs: () => now,
      );
      await recording.recordLearner(_Track());
      await recording.recordBot(_Track());

      Int16List tone(int value, int ms) =>
          Int16List(16 * ms)..fillRange(0, 16 * ms, value);

      // The learner from 0 ms for a second; the bot from 500 ms for a second.
      // Each frame is reported as it ends.
      now = 100;
      learnerTap.frames!(tone(1000, 100), 16000, 1);
      for (var t = 200; t <= 1000; t += 100) {
        now = t;
        learnerTap.frames!(tone(1000, 100), 16000, 1);
      }
      now = 600;
      botTap.frames!(tone(3000, 100), 16000, 1);
      for (var t = 700; t <= 1500; t += 100) {
        now = t;
        botTap.frames!(tone(3000, 100), 16000, 1);
      }

      final result = await recording.stop();
      expect(result, isNotNull);
      final data = ByteData.sublistView(result!.wav, 44);
      int sampleAt(int ms) => data.getInt16(ms * 16 * 2, Endian.little);

      expect(result.durationMs, 1500);
      // Each voice is divided by the two speakers, as a DM call's merge is.
      expect(sampleAt(100), 500); // the learner alone
      expect(sampleAt(700), 2000); // both
      expect(sampleAt(1200), 1500); // the bot alone
    },
  );

  // An Android microphone hands the learner's voice over at 48 kHz, so the
  // mix is at 48 kHz; it is uploaded at 16 kHz, with the same duration.
  test('a 48 kHz mix comes out at 16 kHz with the same duration', () async {
    final learnerTap = _Tap();
    final botTap = _Tap();
    var now = 0;
    final recording = BotCallRecording(
      learnerTap: learnerTap,
      botTap: botTap,
      nowMs: () => now,
    );
    await recording.recordLearner(_Track());
    await recording.recordBot(_Track());
    for (var t = 100; t <= 1000; t += 100) {
      now = t;
      learnerTap.frames!(Int16List(4800)..fillRange(0, 4800, 1000), 48000, 1);
    }
    for (var t = 100; t <= 1000; t += 100) {
      now = t;
      botTap.frames!(Int16List(1600)..fillRange(0, 1600, 3000), 16000, 1);
    }

    final result = await recording.stop();
    expect(result, isNotNull);
    final header = ByteData.sublistView(result!.wav);
    expect(result.sampleRate, 16000);
    expect(header.getUint32(24, Endian.little), 16000);
    expect(header.getUint32(40, Endian.little), result.wav.length - 44);
    expect(result.durationMs, 1000);
    expect((result.wav.length - 44) ~/ 2, 16000, reason: 'one second at 16k');
  });

  // The mix goes up as the encoder made it; a codec failure keeps the WAV.
  test('the mix is encoded for upload, or kept as the WAV when the codec '
      'fails', () async {
    Future<BotCallRecordingResult?> record(CallAudioEncoder encode) async {
      final learnerTap = _Tap();
      final botTap = _Tap();
      var now = 0;
      final recording = BotCallRecording(
        learnerTap: learnerTap,
        botTap: botTap,
        nowMs: () => now,
        encodeAudio: encode,
      );
      await recording.recordLearner(_Track());
      await recording.recordBot(_Track());
      now = 100;
      learnerTap.frames!(Int16List(1600)..fillRange(0, 1600, 1000), 16000, 1);
      botTap.frames!(Int16List(1600)..fillRange(0, 1600, 3000), 16000, 1);
      return recording.stop();
    }

    final ogg = Uint8List.fromList([0x4f, 0x67, 0x67, 0x53, 1]);
    final encoded = await record((_, _) async => ogg);
    expect(encoded!.wav, ogg);
    expect(encoded.mimetype, 'audio/ogg');

    final failed = await record((_, _) async => throw StateError('no codec'));
    expect(failed!.mimetype, 'audio/wav');
    expect(String.fromCharCodes(failed.wav.sublist(0, 4)), 'RIFF');
  });
}
