import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merged_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_repo.dart';
import 'package:fluffychat/routes/chat/calls/transcript_view.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';
import '../get_test_client.dart';

/// What a call recording goes up as, and how a downloaded one is read back,
/// without libopus: the encoder is a stand-in.
void main() {
  final pcm = Uint8List(16000 * 2); // one second of 16 kHz mono silence
  final fakeOgg = Uint8List.fromList([0x4f, 0x67, 0x67, 0x53, 1, 2, 3]);

  test('an encoded recording goes up as Ogg Opus', () async {
    final upload = await callAudioForUpload(
      pcm,
      sampleRate: 16000,
      channels: 1,
      encode: (_, _) async => fakeOgg,
    );
    expect(upload.bytes, fakeOgg);
    expect(upload.codec, kCallAudioOpusCodec);
    expect(upload.mimetype, kCallAudioOggMimetype);
    expect(upload.filename, endsWith('.ogg'));
  });

  test('when the codec fails the recording goes up as the WAV', () async {
    final upload = await callAudioForUpload(
      pcm,
      sampleRate: 16000,
      channels: 1,
      encode: (_, _) async => throw StateError('libopus did not load'),
    );
    expect(upload.codec, kCallAudioWavCodec);
    expect(upload.mimetype, kCallAudioWavMimetype);
    expect(upload.bytes, pcm16ToWav(pcm, sampleRate: 16000, channels: 1));
  });

  test('no encoder, nothing recorded, stereo, or a rate Opus does not take: '
      'the WAV', () async {
    var called = false;
    Future<Uint8List> encode(Uint8List _, int _) async {
      called = true;
      return fakeOgg;
    }

    for (final (bytes, rate, channels, enc) in [
      (pcm, 16000, 1, null),
      (Uint8List(0), 16000, 1, encode),
      (pcm, 16000, 2, encode),
      (pcm, 11025, 1, encode),
    ]) {
      final upload = await callAudioForUpload(
        bytes,
        sampleRate: rate,
        channels: channels,
        encode: enc,
      );
      expect(upload.codec, kCallAudioWavCodec, reason: '$rate/$channels');
    }
    expect(called, isFalse);
  });

  test(
    'a downloaded WAV (every recording before Opus) is read as it is',
    () async {
      final wav = pcm16ToWav(pcm, sampleRate: 48000, channels: 1);
      expect(identical(await callAudioAsWav(wav), wav), isTrue);
      expect(isOggStream(wav), isFalse);
      expect(isOggStream(fakeOgg), isTrue);
    },
  );

  group('playing a call recording', () {
    late Client client;
    setUpAll(() async => client = await getTestClient());
    tearDownAll(() => client.dispose(closeDatabase: true));

    final ogg = MatrixFile(
      bytes: fakeOgg,
      name: 'x.ogg',
      mimeType: 'audio/ogg',
    );
    final decoded = Uint8List.fromList('RIFFdecoded'.codeUnits);
    var decodes = 0;
    Future<Uint8List> decode(Uint8List _) async {
      decodes++;
      return decoded;
    }

    Event message(Room room, Map<String, Object?> content) => Event(
      eventId: r'$m',
      senderId: '@a:x',
      originServerTs: DateTime(2026, 12, 4),
      room: room,
      type: EventTypes.Message,
      content: content,
    );

    // Every call recording the app plays is decoded before the player gets
    // it; an ordinary voice message (another client's Ogg) is not.
    test('a half row, the merged file and an activity copy decode; a voice '
        'message does not', () async {
      final room = Room(id: '!dm:x', client: client);
      final half = halfRecordingPlaybackEvent(
        CallAudioRecording(
          eventId: r'$half',
          senderId: '@a:x',
          originServerTs: DateTime(2026, 12, 4),
          content: const CallAudioContent(
            callKey: 'k',
            deviceId: 'D',
            url: 'mxc://x/half',
            mimetype: 'audio/ogg',
            size: 7,
            durationMs: 1000,
            sampleRate: 16000,
            channels: 1,
            codec: kCallAudioOpusCodec,
          ),
        ),
        room,
      );
      final merged = mergedRecordingPlaybackEvent(
        CallAudioMergedRecording(
          eventId: r'$merged',
          senderId: '@a:x',
          originServerTs: DateTime(2026, 12, 4),
          content: const CallAudioMergedContent(
            callKey: 'k',
            url: 'mxc://x/merged',
            mimetype: 'audio/ogg',
            size: 7,
            durationMs: 1000,
            sampleRate: 16000,
            channels: 1,
            codec: kCallAudioOpusCodec,
            mergedStartSfuMs: 0,
            sourceEventIds: [r'$half'],
            complete: true,
          ),
        ),
        room,
      );
      final copy = message(room, {
        'msgtype': MessageTypes.Audio,
        'url': 'mxc://x/c',
        ActivityCallCopy.marker: {'call_key': 'k'},
      });
      final voice = message(room, {
        'msgtype': MessageTypes.Audio,
        'url': 'mxc://x/v',
        'info': {'mimetype': 'audio/ogg'},
      });

      for (final event in [half, merged, copy]) {
        expect(isCallRecordingEvent(event), isTrue);
        final played = await callRecordingFileToPlay(
          event,
          ogg,
          decode: decode,
        );
        expect(played.bytes, decoded);
        expect(played.mimeType, kCallAudioWavMimetype);
      }
      expect(decodes, 3);

      expect(isCallRecordingEvent(voice), isFalse);
      final played = await callRecordingFileToPlay(voice, ogg, decode: decode);
      expect(identical(played, ogg), isTrue);
      expect(decodes, 3);
    });
  });
}
