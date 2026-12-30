import 'dart:convert';
import 'dart:typed_data';

/// The Ogg Opus container for a call recording: one mono Opus stream, as
/// RFC 7845 lays it out. Only what this app's own files need: the reader
/// reads what [writeOggOpus] writes (and any well-formed single-stream file
/// with whole packets per page boundary handling below).
///
/// Granule positions count 48 kHz samples from the start of the decoded
/// stream, the encoder's [preSkip] included.
const kOggOpusGranuleRate = 48000;

/// A parsed Ogg Opus stream: its header fields and audio packets, in order.
class OggOpusStream {
  final int channels;

  /// Samples (48 kHz) the decoder output starts with that are not audio.
  final int preSkip;

  /// The rate the audio was recorded at, as the header says (informational:
  /// Opus always decodes at a rate the decoder chooses).
  final int inputSampleRate;

  final List<Uint8List> packets;

  /// The last page's granule position: [preSkip] plus the audio length in
  /// 48 kHz samples, which trims the final packet's padding.
  final int finalGranule;

  const OggOpusStream({
    required this.channels,
    required this.preSkip,
    required this.inputSampleRate,
    required this.packets,
    required this.finalGranule,
  });

  /// The audio's length in 48 kHz samples, pre-skip and padding removed.
  int get audioSamples48k => finalGranule - preSkip;
}

/// Thrown when bytes are not an Ogg Opus stream this reader can read.
class OggOpusFormatException implements Exception {
  final String message;
  const OggOpusFormatException(this.message);

  @override
  String toString() => 'OggOpusFormatException: $message';
}

/// Packets of a page, at most: 50 packets of 20 ms make a page a second.
const _packetsPerPage = 50;

/// [packets] (Opus packets of [frameSamples48k] each, at 48 kHz units) as an
/// Ogg Opus file. [audioSamples48k] is the real audio length (the last
/// packet is usually padded), so the final granule is exact.
Uint8List writeOggOpus({
  required List<Uint8List> packets,
  required int channels,
  required int preSkip,
  required int inputSampleRate,
  required int frameSamples48k,
  required int audioSamples48k,
  int serial = 0x50414e47,
  String vendor = 'pangea',
}) {
  final out = BytesBuilder(copy: false);
  var sequence = 0;

  final head = ByteData(19)
    ..setUint8(8, 1) // version
    ..setUint8(9, channels)
    ..setUint16(10, preSkip, Endian.little)
    ..setUint32(12, inputSampleRate, Endian.little)
    ..setInt16(16, 0, Endian.little) // output gain
    ..setUint8(18, 0); // mapping family 0: mono or stereo
  final headBytes = head.buffer.asUint8List()
    ..setRange(0, 8, ascii.encode('OpusHead'));
  out.add(
    _page(
      [headBytes],
      headerType: 0x02, // beginning of stream
      granule: 0,
      serial: serial,
      sequence: sequence++,
    ),
  );

  final vendorBytes = utf8.encode(vendor);
  final tags = ByteData(8 + 4 + vendorBytes.length + 4);
  final tagBytes = tags.buffer.asUint8List()
    ..setRange(0, 8, ascii.encode('OpusTags'));
  tags.setUint32(8, vendorBytes.length, Endian.little);
  tagBytes.setRange(12, 12 + vendorBytes.length, vendorBytes);
  tags.setUint32(12 + vendorBytes.length, 0, Endian.little); // no comments
  out.add(
    _page(
      [tagBytes],
      headerType: 0,
      granule: 0,
      serial: serial,
      sequence: sequence++,
    ),
  );

  final finalGranule = preSkip + audioSamples48k;
  var granule = 0;
  var i = 0;
  while (i < packets.length) {
    // As many whole packets as fit: at most [_packetsPerPage], and at most
    // 255 lacing values (a 1275-byte packet takes six).
    var end = i;
    var lacing = 0;
    while (end < packets.length && end - i < _packetsPerPage) {
      final needs = packets[end].length ~/ 255 + 1;
      if (lacing + needs > 255) break;
      lacing += needs;
      end++;
    }
    final last = end == packets.length;
    granule += (end - i) * frameSamples48k;
    out.add(
      _page(
        packets.sublist(i, end),
        headerType: last ? 0x04 : 0, // end of stream on the last page
        granule: last ? finalGranule : granule,
        serial: serial,
        sequence: sequence++,
      ),
    );
    i = end;
  }
  if (packets.isEmpty) {
    out.add(
      _page(
        const [],
        headerType: 0x04,
        granule: finalGranule,
        serial: serial,
        sequence: sequence++,
      ),
    );
  }
  return out.takeBytes();
}

/// One Ogg page holding [packets] whole (each fits: an Opus packet is at most
/// 1275 bytes, six lacing values).
Uint8List _page(
  List<Uint8List> packets, {
  required int headerType,
  required int granule,
  required int serial,
  required int sequence,
}) {
  final lacing = <int>[];
  for (final p in packets) {
    var left = p.length;
    while (left >= 255) {
      lacing.add(255);
      left -= 255;
    }
    lacing.add(left);
  }
  if (lacing.length > 255) {
    throw ArgumentError('Too many packets for one Ogg page');
  }
  final bodyLength = packets.fold<int>(0, (n, p) => n + p.length);
  final page = Uint8List(27 + lacing.length + bodyLength);
  final view = ByteData.sublistView(page);
  page.setRange(0, 4, ascii.encode('OggS'));
  view
    ..setUint8(4, 0) // version
    ..setUint8(5, headerType)
    // Split by arithmetic, not shifts: on the web shifts are 32-bit.
    ..setUint32(6, granule % 0x100000000, Endian.little)
    ..setUint32(10, granule ~/ 0x100000000, Endian.little)
    ..setUint32(14, serial, Endian.little)
    ..setUint32(18, sequence, Endian.little)
    ..setUint32(22, 0, Endian.little) // CRC, filled in below
    ..setUint8(26, lacing.length);
  page.setRange(27, 27 + lacing.length, lacing);
  var at = 27 + lacing.length;
  for (final p in packets) {
    page.setRange(at, at + p.length, p);
    at += p.length;
  }
  view.setUint32(22, _crc(page), Endian.little);
  return page;
}

/// Reads an Ogg Opus stream: header, packets in order, final granule. Checks
/// each page's capture pattern and CRC.
OggOpusStream readOggOpus(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  final packets = <Uint8List>[];
  final pending = BytesBuilder(copy: true);
  var at = 0;
  var lastGranule = 0;
  var sawEnd = false;
  while (at < bytes.length) {
    if (at + 27 > bytes.length ||
        bytes[at] != 0x4f ||
        bytes[at + 1] != 0x67 ||
        bytes[at + 2] != 0x67 ||
        bytes[at + 3] != 0x53) {
      throw const OggOpusFormatException('not an Ogg page');
    }
    final headerType = bytes[at + 5];
    final granuleLow = view.getUint32(at + 6, Endian.little);
    final granuleHigh = view.getUint32(at + 10, Endian.little);
    final segments = bytes[at + 26];
    final headerLength = 27 + segments;
    if (at + headerLength > bytes.length) {
      throw const OggOpusFormatException('truncated page header');
    }
    var bodyLength = 0;
    for (var i = 0; i < segments; i++) {
      bodyLength += bytes[at + 27 + i];
    }
    final pageEnd = at + headerLength + bodyLength;
    if (pageEnd > bytes.length) {
      throw const OggOpusFormatException('truncated page');
    }
    final page = Uint8List.fromList(bytes.sublist(at, pageEnd));
    final stored = view.getUint32(at + 22, Endian.little);
    ByteData.sublistView(page).setUint32(22, 0, Endian.little);
    if (_crc(page) != stored) {
      throw const OggOpusFormatException('page CRC mismatch');
    }
    var body = at + headerLength;
    for (var i = 0; i < segments; i++) {
      final len = bytes[at + 27 + i];
      pending.add(bytes.sublist(body, body + len));
      body += len;
      if (len < 255) packets.add(pending.takeBytes());
    }
    if (!(granuleLow == 0xffffffff && granuleHigh == 0xffffffff)) {
      lastGranule = granuleHigh * 0x100000000 + granuleLow;
    }
    if (headerType & 0x04 != 0) sawEnd = true;
    at = pageEnd;
  }
  if (packets.length < 2) {
    throw const OggOpusFormatException('missing Opus headers');
  }
  final head = packets[0];
  if (head.length < 19 || ascii.decode(head.sublist(0, 8)) != 'OpusHead') {
    throw const OggOpusFormatException('missing OpusHead');
  }
  final tags = packets[1];
  if (tags.length < 8 || ascii.decode(tags.sublist(0, 8)) != 'OpusTags') {
    throw const OggOpusFormatException('missing OpusTags');
  }
  if (!sawEnd) {
    throw const OggOpusFormatException('no end of stream');
  }
  final headView = ByteData.sublistView(head);
  return OggOpusStream(
    channels: head[9],
    preSkip: headView.getUint16(10, Endian.little),
    inputSampleRate: headView.getUint32(12, Endian.little),
    packets: packets.sublist(2),
    finalGranule: lastGranule,
  );
}

/// The Ogg page CRC: CRC-32, polynomial 0x04c11db7, not reflected, initial
/// value 0, no final xor, over the page with its CRC field zeroed.
int _crc(Uint8List data) {
  var crc = 0;
  for (final b in data) {
    crc = ((crc << 8) & 0xffffffff) ^ _crcTable[((crc >> 24) ^ b) & 0xff];
  }
  return crc;
}

final Uint32List _crcTable = () {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var r = i << 24;
    for (var j = 0; j < 8; j++) {
      r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04c11db7) : (r << 1);
      r &= 0xffffffff;
    }
    table[i] = r;
  }
  return table;
}();
