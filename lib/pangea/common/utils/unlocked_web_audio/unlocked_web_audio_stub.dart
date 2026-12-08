/// Off the web there is no page to unlock: native players start sound without
/// a tap. Web implementation: unlocked_web_audio_web.dart.
bool get isAvailable => false;

Future<bool> play(
  String channel,
  String url, {
  required double speed,
  required double volume,
}) => throw UnsupportedError('Unlocked web audio exists only on the web');

void stop(String channel) {}
