import 'dart:typed_data';

/// A finished recording, as the chat sends it.
class RecordingResult {
  const RecordingResult({
    required this.wav,
    required this.milliseconds,
    required this.waveform,
  });

  final Uint8List wav;
  final int milliseconds;
  final List<int> waveform;
}
