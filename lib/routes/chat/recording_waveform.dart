import 'package:fluffychat/routes/chat/audio_player.dart';

/// The bars a voice message shows, made from how loud a recording was.
abstract final class RecordingWaveform {
  /// The loudest value a bar can have (MSC1767).
  static const int _maxBar = 1024;

  /// [amplitudes] are 0 to 100, one for each piece of the recording.
  static List<int> fromAmplitudes(List<double> amplitudes) {
    const barCount = AudioPlayerWidget.wavesCount;
    final step = amplitudes.length < barCount
        ? 1
        : (amplitudes.length / barCount).round();
    return [
      for (var i = 0; i < amplitudes.length; i += step)
        (amplitudes[i] / 100 * _maxBar).round(),
    ];
  }
}
