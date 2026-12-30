import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:matrix/matrix.dart';
import 'package:opus_codec_dart/opus_codec_dart.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/ogg_opus.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';

import 'package:fluffychat/routes/chat/calls/call_audio_opus_loader_io.dart'
    if (dart.library.js_interop) 'package:fluffychat/routes/chat/calls/call_audio_opus_loader_web.dart';

/// The codec a call recording is uploaded in: Opus in Ogg, about a tenth of
/// the 16 kHz WAV. A recording whose encode failed goes up as the WAV
/// ([kCallAudioWavCodec]); readers take both.
const kCallAudioOpusCodec = 'opus';
const kCallAudioOggMimetype = 'audio/ogg';

/// The WAV a recording is uploaded as when it cannot be encoded, and what
/// every recording made before Opus is.
const kCallAudioWavCodec = 'pcm16';
const kCallAudioWavMimetype = 'audio/wav';

/// libopus's lookahead for the voip application, 6.5 ms, in 48 kHz samples:
/// the decoder output that comes before the audio. Fixed by libopus (checked
/// against `OPUS_GET_LOOKAHEAD` on a host build); read as a constant because
/// the package's control call is not safe to use on iOS and the web.
const _preSkip48k = 312;

/// Rates Opus encodes at directly.
const _opusRates = {8000, 12000, 16000, 24000, 48000};

/// A call recording ready to upload: its bytes and what the event says
/// about them.
class CallAudioUpload {
  final Uint8List bytes;
  final String codec;
  final String mimetype;
  final String filename;

  const CallAudioUpload({
    required this.bytes,
    required this.codec,
    required this.mimetype,
    required this.filename,
  });

  bool get isOpus => codec == kCallAudioOpusCodec;
}

/// Encodes mono PCM16 [pcm] at [sampleRate] for upload. Throws when it
/// cannot (see [callAudioForUpload] for the safe entry point).
typedef CallAudioEncoder =
    Future<Uint8List> Function(Uint8List pcm, int sampleRate);

/// The recording [pcm] (mono PCM16, little-endian) at [sampleRate] as it is
/// uploaded: Ogg Opus through [encode] ([encodeCallAudioOpus] in the app),
/// or the WAV when there is no [encode] or it cannot be used (not mono, a
/// rate Opus does not take, or the codec failing to load or encode). A
/// recording is never lost to the codec; a failure is logged.
Future<CallAudioUpload> callAudioForUpload(
  Uint8List pcm, {
  required int sampleRate,
  required int channels,
  required CallAudioEncoder? encode,
}) async {
  CallAudioUpload wav() => CallAudioUpload(
    bytes: pcm16ToWav(pcm, sampleRate: sampleRate, channels: channels),
    codec: kCallAudioWavCodec,
    mimetype: kCallAudioWavMimetype,
    filename: 'call_audio.wav',
  );
  // An empty recording is never encoded: an Opus file of nothing would
  // still claim the encoder's lookahead as audio.
  if (encode == null ||
      pcm.isEmpty ||
      channels != 1 ||
      !_opusRates.contains(sampleRate)) {
    return wav();
  }
  try {
    final ogg = await encode(pcm, sampleRate);
    return CallAudioUpload(
      bytes: ogg,
      codec: kCallAudioOpusCodec,
      mimetype: kCallAudioOggMimetype,
      filename: 'call_audio.ogg',
    );
  } catch (e, s) {
    Logs().w('Could not encode a call recording; uploading it as WAV', e, s);
    ErrorHandler.logError(
      e: e,
      s: s,
      data: {'sampleRate': sampleRate, 'bytes': pcm.length},
      level: SentryLevel.warning,
    );
    return wav();
  }
}

/// Encodes mono PCM16 [pcm] at [sampleRate] to Ogg Opus with libopus: voip,
/// 20 ms frames, libopus's own bitrate for the rate (about 19 kbps VBR at
/// 16 kHz). Off the main isolate on native; on the web in place, yielding.
Future<Uint8List> encodeCallAudioOpus(Uint8List pcm, int sampleRate) =>
    runWithOpus((yieldNow) => _encode(pcm, sampleRate, yieldNow));

/// Whether [bytes] are an Ogg stream (a recording uploaded as Opus).
bool isOggStream(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x4f &&
    bytes[1] == 0x67 &&
    bytes[2] == 0x67 &&
    bytes[3] == 0x53;

/// The rate a recording is decoded at: what the merge, the player and the
/// whole-call transcription read.
const kCallAudioDecodeRate = 16000;

/// [bytes] of a downloaded recording as the WAV everything after the
/// download reads: decoded from Ogg Opus to 16 kHz mono PCM16, or returned
/// unchanged when they are already a WAV (every recording made before Opus,
/// and one whose encode failed).
Future<Uint8List> callAudioAsWav(Uint8List bytes) async {
  if (!isOggStream(bytes)) return bytes;
  return runWithOpus((yieldNow) => _decodeToWav(bytes, yieldNow));
}

Future<Uint8List> _encode(
  Uint8List pcm,
  int sampleRate,
  Future<void> Function() yieldNow,
) async {
  final frame = sampleRate ~/ 50; // 20 ms
  final samples = pcm.lengthInBytes ~/ 2;
  final source = ByteData.sublistView(pcm);
  final factor = kOggOpusGranuleRate ~/ sampleRate;
  // Enough frames to carry the audio past the encoder's lookahead.
  final frames = (samples + _preSkip48k ~/ factor + frame - 1) ~/ frame;
  final encoder = BufferedOpusEncoder(
    sampleRate: sampleRate,
    channels: 1,
    application: Application.voip,
  );
  final packets = <Uint8List>[];
  try {
    final input = Int16List(frame);
    final inputBytes = input.buffer.asUint8List();
    for (var f = 0; f < frames; f++) {
      final start = f * frame;
      for (var i = 0; i < frame; i++) {
        final s = start + i;
        input[i] = s < samples ? source.getInt16(s * 2, Endian.little) : 0;
      }
      encoder.inputBuffer.setAll(0, inputBytes);
      encoder.inputBufferIndex = inputBytes.length;
      packets.add(Uint8List.fromList(encoder.encode()));
      if (f % 250 == 249) await yieldNow();
    }
  } finally {
    encoder.destroy();
  }
  return writeOggOpus(
    packets: packets,
    channels: 1,
    preSkip: _preSkip48k,
    inputSampleRate: sampleRate,
    frameSamples48k: frame * factor,
    audioSamples48k: samples * factor,
  );
}

Future<Uint8List> _decodeToWav(
  Uint8List ogg,
  Future<void> Function() yieldNow,
) async {
  final stream = readOggOpus(ogg);
  if (stream.channels != 1) {
    throw const OggOpusFormatException('not a mono recording');
  }
  const factor = kOggOpusGranuleRate ~/ kCallAudioDecodeRate;
  final decoder = SimpleOpusDecoder(
    sampleRate: kCallAudioDecodeRate,
    channels: 1,
  );
  final decoded = BytesBuilder(copy: false);
  try {
    for (var i = 0; i < stream.packets.length; i++) {
      final pcm = decoder.decode(input: stream.packets[i]);
      decoded.add(Uint8List.fromList(pcm.buffer.asUint8List()));
      if (i % 250 == 249) await yieldNow();
    }
  } finally {
    decoder.destroy();
  }
  final all = decoded.takeBytes();
  // Pre-skip off the front; the padding of the last packet off the end.
  final skip = stream.preSkip ~/ factor * 2;
  var length = stream.audioSamples48k ~/ factor * 2;
  if (skip + length > all.length) length = all.length - skip;
  if (length < 0) length = 0;
  return pcm16ToWav(
    Uint8List.sublistView(all, skip, skip + length),
    sampleRate: kCallAudioDecodeRate,
    channels: 1,
  );
}

// ------------------------------------------------------------ playback

/// Marks an `m.audio` event built only to play a call recording (a half or
/// the merged file, relabelled for [callRecordingPlaybackEvent]). Never sent.
const kCallRecordingPlaybackKey = 'pangea.call_recording';

/// Whether [event] plays a call recording: one relabelled for playback, or
/// an activity's call copy in its session (`pangea.activity_call`). Every
/// call recording the app plays is one of these; an ordinary voice message
/// is neither.
bool isCallRecordingEvent(Event? event) =>
    event != null &&
    (event.content[kCallRecordingPlaybackKey] != null ||
        event.content[ActivityCallCopy.marker] != null);

/// A call recording (a `pangea.call_audio` half or the
/// `pangea.call_audio_merged` file) presented as an ordinary `m.audio`
/// message, so the audio player can download and play it: the SDK's
/// attachment download refuses any event that is not `m.room.message`. The
/// url, mimetype and size are the recording's own; nothing is re-uploaded.
/// It carries [kCallRecordingPlaybackKey], so [isCallRecordingEvent] knows it.
Event callRecordingPlaybackEvent({
  required String eventId,
  required String senderId,
  required DateTime originServerTs,
  required Room room,
  required String url,
  required String mimetype,
  required int size,
  required int durationMs,
}) => Event(
  eventId: eventId,
  senderId: senderId,
  originServerTs: originServerTs,
  room: room,
  type: EventTypes.Message,
  content: {
    'msgtype': MessageTypes.Audio,
    'body': mimetype == kCallAudioOggMimetype
        ? 'call_audio.ogg'
        : 'call_audio.wav',
    'url': url,
    'info': {'mimetype': mimetype, 'size': size, 'duration': durationMs},
    kCallRecordingPlaybackKey: true,
  },
);

/// The file a player is handed for a call recording: an Ogg Opus one
/// decoded to the WAV every platform plays (iOS's player and older Safari
/// take no Ogg), anything else as it is. A decode failure is logged and the
/// original bytes are played. Every player of a call recording goes through
/// this; nothing else does.
Future<MatrixFile> playableCallRecording(
  MatrixFile file, {
  @visibleForTesting Future<Uint8List> Function(Uint8List ogg)? decode,
}) async {
  if (!isOggStream(file.bytes)) return file;
  try {
    return MatrixFile(
      bytes: await (decode ?? callAudioAsWav)(file.bytes),
      name: 'call_audio.wav',
      mimeType: kCallAudioWavMimetype,
    );
  } catch (e, s) {
    // silent-ok: the Ogg itself is tried as it is.
    Logs().w('Could not decode a call recording to play it', e, s);
    return file;
  }
}

/// What a player of [event] plays for [file]: [playableCallRecording] for
/// a call recording ([isCallRecordingEvent]), [file] unchanged otherwise (an
/// ordinary voice message plays exactly as it always has).
Future<MatrixFile> callRecordingFileToPlay(
  Event? event,
  MatrixFile file, {
  @visibleForTesting Future<Uint8List> Function(Uint8List ogg)? decode,
}) async => isCallRecordingEvent(event)
    ? playableCallRecording(file, decode: decode)
    : file;
