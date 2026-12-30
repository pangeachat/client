import 'dart:js_interop';

/// The bridge web/index.html defines as `window.pangeaUnlockedAudio`.
extension type _UnlockedAudio._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> play(
    String channel,
    String url,
    double rate,
    double volume,
  );
  external void stop(String channel);
}

@JS('pangeaUnlockedAudio')
external _UnlockedAudio? get _unlockedAudio;

bool get isAvailable => _unlockedAudio != null;

Future<bool> play(
  String channel,
  String url, {
  required double speed,
  required double volume,
}) async {
  final bridge = _unlockedAudio;
  if (bridge == null) {
    throw StateError('web/index.html defines no pangeaUnlockedAudio');
  }
  final reachedEnd = await bridge.play(channel, url, speed, volume).toDart;
  return reachedEnd.toDart;
}

void stop(String channel) => _unlockedAudio?.stop(channel);
