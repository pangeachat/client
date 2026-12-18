import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/dosage/dosage_signal_identity.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_sink.dart';
import 'package:fluffychat/routes/chat/calls/call_upload_gate.dart';
import 'package:fluffychat/routes/chat/calls/pcm_chunker.dart';
import 'package:fluffychat/routes/chat/calls/recording_transcription.dart';
import 'package:fluffychat/routes/chat/calls/transcript_assembly.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';

/// A friend call's spoken time: each learner's own words, summed from the word
/// timings, carried on their DM half and into their session copy, so the
/// partner's device can credit it as listening.

/// A response in the route's shape whose words carry [timings] as
/// (word, start, end); a null start or end is a word the provider did not
/// time.
SpeechToTextResponseModel said(List<(String, int?, int?)> timings) =>
    SpeechToTextResponseModel.fromJson({
      'results': [
        {
          'transcripts': [
            {
              'transcript': timings.map((t) => t.$1).join(' '),
              'confidence': 100,
              'lang_code': 'es-ES',
              'words_per_hr': 9391,
              'word_timings': [
                for (final (word, start, end) in timings)
                  {
                    'word': word,
                    'start_time_ms': ?start,
                    'end_time_ms': ?end,
                    'confidence': 100,
                  },
              ],
              'stt_tokens': const [],
            },
          ],
        },
      ],
    });

void main() {
  setUp(CallUploadGate.resetShared);

  group('spoken time', () {
    test('the live path sums each timed word of every chunk; an untimed or '
        'out-of-chunk word adds nothing', () async {
      final responses = [
        // 360 + 180 + 280; "eh" has no end and adds nothing, and a timed
        // blank entry is no word the transcript keeps.
        said([
          (' ', 0, 100),
          ('Hola', 120, 480),
          ('qué', 520, 700),
          ('tal', 720, 1000),
          ('eh', 1100, null),
        ]),
        // 400; a word ending past the one-second chunk adds nothing.
        said([('bien', 100, 500), ('y', 900, 1400)]),
      ];
      var call = 0;
      final sink = CallTranscriptSink(
        userL1: 'en',
        userL2: 'es',
        transcribe: (_) async => responses[call++],
      );
      for (final index in [0, 1]) {
        await sink.deliver(
          PcmChunk(
            pcm: Uint8List(32000),
            sampleRate: 16000,
            channels: 1,
            index: index,
            startedAtMs: 1000 + index * 1000,
          ),
        );
      }
      expect(sink.spokenMs, 1220);

      final silent = CallTranscriptSink(
        userL1: 'en',
        userL2: 'es',
        transcribe: (_) async => said([('mm', null, null)]),
      );
      await silent.deliver(
        PcmChunk(
          pcm: Uint8List(32000),
          sampleRate: 16000,
          channels: 1,
          index: 0,
          startedAtMs: 1000,
        ),
      );
      // Nothing timed: not measured, never zero.
      expect(silent.spokenMs, isNull);
    });

    test('the recording path sums the words of the whole recording, a long '
        'one across its pieces', () async {
      int? spoken;
      // One second at 16 kHz mono, one piece.
      await transcribeRecordingPcm(
        Uint8List(32000),
        startedAtMs: 1000,
        sampleRate: 16000,
        channels: 1,
        durationMs: 1000,
        transcribe: (_) async =>
            said([('', 0, 100), ('Hola', 120, 480), ('tal', 720, 1000)]),
        l1: 'en',
        l2: 'es',
        onSpokenMs: (ms) => spoken = ms,
      );
      expect(spoken, 640);

      // The same second in two half-second pieces: each piece's words count
      // within that piece, and one past its piece adds nothing.
      final pieces = [
        said([('Hola', 100, 400), (' ', 400, 500)]),
        said([('tal', 0, 250), ('ya', 300, 900)]),
      ];
      var call = 0;
      spoken = null;
      final segments = await transcribeRecordingPcm(
        Uint8List(32000),
        startedAtMs: 1000,
        sampleRate: 16000,
        channels: 1,
        durationMs: 1000,
        transcribe: (_) async => pieces[call++],
        l1: 'en',
        l2: 'es',
        maxSttPieceBytes: 16000,
        onSpokenMs: (ms) => spoken = ms,
      );
      expect(call, 2);
      expect(segments, isNotEmpty);
      expect(spoken, 550);
    });
  });

  group('carried on the half and into the copy', () {
    Map<String, dynamic> half({int? spokenMs}) => CallTranscriptContent(
      callKey: r'$call',
      segments: const [],
      accounting: const HalfAccounting(chunksCaptured: 1, declared: true),
      spokenMs: spokenMs,
    ).toJson();

    Map<String, dynamic> copyOf(Map<String, dynamic> transcript) =>
        ActivityCallCopy.build(
          callKey: r'$call',
          startedAtMs: 1000,
          transcript: transcript,
          transcriptEventId: r'$half',
          audio: null,
          audioEventId: null,
          deviceId: 'DEV',
        );

    test('the own copy carries the half\'s spoken time; a half without it '
        'gives a copy without it', () {
      final timed = half(spokenMs: 4200);
      expect(timed['spoken_ms'], 4200);
      expect(CallTranscriptContent.fromJson(timed)!.spokenMs, 4200);
      final copy = copyOf(timed);
      expect((copy[ActivityCallCopy.marker] as Map)['spoken_ms'], 4200);
      expect(ActivityCallCopy.spokenMsOf(copy), 4200);

      final untimed = half();
      expect(untimed.containsKey('spoken_ms'), isFalse);
      // Missing reads as not measured, never as zero.
      expect(CallTranscriptContent.fromJson(untimed)!.spokenMs, isNull);
      final bare = copyOf(untimed);
      expect(
        (bare[ActivityCallCopy.marker] as Map).containsKey('spoken_ms'),
        isFalse,
      );
      expect(ActivityCallCopy.spokenMsOf(bare), isNull);
    });
  });

  test('the derived playback id is a valid version-4 UUID, the same for the '
      'same copy and different for another', () {
    final v4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    final id = DosageSignalIdentity.uuidV4From(r'$partnerCopy:x');
    expect(id, matches(v4));
    expect(DosageSignalIdentity.uuidV4From(r'$partnerCopy:x'), id);
    expect(DosageSignalIdentity.uuidV4From(r'$otherCopy:x'), isNot(id));
    expect(DosageSignalIdentity.uuidV4(), matches(v4));
  });
}
