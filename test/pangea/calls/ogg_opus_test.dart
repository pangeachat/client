import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/ogg_opus.dart';

/// The Ogg layer around a call recording's Opus packets, with stand-in
/// packets: no codec needed.
void main() {
  // Lengths around the lacing boundaries (255, 510) and enough packets for
  // several pages.
  List<Uint8List> packets() {
    final random = Random(7);
    return [
      for (var i = 0; i < 173; i++)
        Uint8List.fromList(
          List.generate(
            [1, 60, 254, 255, 256, 510, 700, 1275][i % 8],
            (_) => random.nextInt(256),
          ),
        ),
    ];
  }

  test('packets, header and length come back as written', () {
    final written = packets();
    final ogg = writeOggOpus(
      packets: written,
      channels: 1,
      preSkip: 312,
      inputSampleRate: 16000,
      frameSamples48k: 960,
      audioSamples48k: 173 * 960 - 500,
    );
    expect(String.fromCharCodes(ogg.sublist(0, 4)), 'OggS');
    final read = readOggOpus(ogg);
    expect(read.channels, 1);
    expect(read.preSkip, 312);
    expect(read.inputSampleRate, 16000);
    expect(read.finalGranule, 312 + 173 * 960 - 500);
    expect(read.audioSamples48k, 173 * 960 - 500);
    expect(read.packets.length, written.length);
    for (var i = 0; i < written.length; i++) {
      expect(read.packets[i], written[i], reason: 'packet $i');
    }
  });

  test('a damaged page is refused, not misread', () {
    final ogg = writeOggOpus(
      packets: packets(),
      channels: 1,
      preSkip: 312,
      inputSampleRate: 16000,
      frameSamples48k: 960,
      audioSamples48k: 960,
    );
    final damaged = Uint8List.fromList(ogg)..[ogg.length - 10] ^= 0xff;
    expect(
      () => readOggOpus(damaged),
      throwsA(
        isA<OggOpusFormatException>().having(
          (e) => e.message,
          'message',
          'page CRC mismatch',
        ),
      ),
    );
    expect(
      () => readOggOpus(Uint8List.fromList('RIFF....WAVE'.codeUnits)),
      throwsA(isA<OggOpusFormatException>()),
    );
  });

  // The largest legal packets take six lacing values each: a page holds no
  // more than 255, so they spread over more pages.
  test('large packets are split across pages within the lacing limit', () {
    final big = [
      for (var i = 0; i < 120; i++) Uint8List(1275)..fillRange(0, 1275, i),
    ];
    final ogg = writeOggOpus(
      packets: big,
      channels: 1,
      preSkip: 312,
      inputSampleRate: 16000,
      frameSamples48k: 960,
      audioSamples48k: 120 * 960,
    );
    final read = readOggOpus(ogg);
    expect(read.packets.length, 120);
    for (var i = 0; i < 120; i++) {
      expect(read.packets[i], big[i]);
    }
    expect(read.finalGranule, 312 + 120 * 960);
  });
}
