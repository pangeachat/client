import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

@JS('navigator.mediaDevices')
external _MediaDevices get _mediaDevices;

extension type _MediaDevices(JSObject _) implements JSObject {
  external JSPromise<_MediaStream> getUserMedia(JSObject? constraints);
}

extension type _MediaStream(JSObject _) implements JSObject {
  external JSArray<_MediaStreamTrack> getAudioTracks();
}

extension type _MediaStreamTrack(JSObject _) implements JSObject {
  external void stop();
  external void addEventListener(String type, JSFunction listener);
}

/// Hears what the recorder package doesn't pass on from the browser. Its
/// `startStream` never answers when the microphone is refused, and it sends
/// silence when the microphone is unplugged or taken away.
abstract final class BrowserMicrophone {
  static const String _open = 'getUserMedia';

  /// Runs [start], which opens the microphone once. Throws the browser's error
  /// when it won't open, such as `NotAllowedError` when the learner refuses.
  /// [onLost] fires if the open microphone ends, but not when it is turned off.
  static Future<T> watch<T>(
    Future<T> Function() start, {
    required Duration startTimeout,
    required VoidCallback onLost,
  }) async {
    final failed = Completer<T>();
    Timer? slowStart;

    Future<void> follow(JSPromise<_MediaStream> opening) async {
      try {
        final stream = await opening.toDart;
        final tracks = stream.getAudioTracks().toDart;
        for (final track in tracks) {
          track.addEventListener('ended', ((JSAny? _) => onLost()).toJS);
        }
        slowStart = Timer(startTimeout, () {
          for (final track in tracks) {
            track.stop();
          }
          failed.completeError(TimeoutException('recorder', startTimeout));
        });
      } catch (e, s) {
        failed.completeError(e, s);
      }
    }

    // In front of the browser's own function for this one call.
    final browsers = _mediaDevices[_open];
    JSPromise<_MediaStream> openOnce(JSObject? constraints) {
      _mediaDevices[_open] = browsers;
      final opening = _mediaDevices.getUserMedia(constraints);
      unawaited(follow(opening));
      return opening;
    }

    _mediaDevices[_open] = openOnce.toJS;
    try {
      return await Future.any([start(), failed.future]);
    } finally {
      slowStart?.cancel();
      _mediaDevices[_open] = browsers;
    }
  }
}
