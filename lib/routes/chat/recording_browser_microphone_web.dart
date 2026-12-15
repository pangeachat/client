import 'dart:js_interop';

@JS('navigator.mediaDevices.getUserMedia')
external JSPromise<_MediaStream> _getUserMedia(_Constraints constraints);

extension type _Constraints._(JSObject _) implements JSObject {
  external factory _Constraints({bool audio});
}

extension type _MediaStream(JSObject _) implements JSObject {
  external JSArray<_MediaStreamTrack> getTracks();
}

extension type _MediaStreamTrack(JSObject _) implements JSObject {
  external void stop();
}

/// The microphone, opened by the browser itself. The recorder package never
/// answers when a browser refuses it (its `startStream` hangs), so this asks.
class BrowserMicrophone {
  final _MediaStream _stream;

  BrowserMicrophone._(this._stream);

  /// Throws the browser's `NotAllowedError` when the learner refuses.
  static Future<BrowserMicrophone> open() async => BrowserMicrophone._(
    await _getUserMedia(_Constraints(audio: true)).toDart,
  );

  void close() {
    for (final track in _stream.getTracks().toDart) {
      track.stop();
    }
  }
}
