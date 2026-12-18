import 'package:fluffychat/pangea/common/utils/unlocked_web_audio/unlocked_web_audio_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/pangea/common/utils/unlocked_web_audio/unlocked_web_audio_web.dart'
    as platform;

/// A long-lived audio element on the web page, unlocked by the learner's
/// first tap (web/index.html, #9994).
///
/// iPhone browsers refuse to start a NEW audio element that a tap did not
/// start, so sound the app starts on its own — a bot reply read aloud, the
/// level-up chime — fails with NotAllowedError when it creates a player of
/// its own. Playing through one of these elements instead works for as long
/// as the page is open. One element per channel, so a chime cannot cut off a
/// reply.
enum UnlockedAudioChannel { tts, effects }

abstract final class UnlockedWebAudio {
  /// Whether the page offers the unlocked elements: only on the web, and only
  /// when the page carries the script that makes them.
  static bool get isAvailable => platform.isAvailable;

  /// Plays [url] on [channel], replacing whatever the channel was playing.
  ///
  /// Resolves `true` when the sound reached its end and `false` when [stop]
  /// or a later [play] cut it off. Throws when the browser will not play it,
  /// for example before the learner's first tap.
  static Future<bool> play(
    UnlockedAudioChannel channel,
    String url, {
    double speed = 1.0,
    double volume = 1.0,
  }) => platform.play(channel.name, url, speed: speed, volume: volume);

  static void stop(UnlockedAudioChannel channel) => platform.stop(channel.name);
}
