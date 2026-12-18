import 'package:flutter/foundation.dart';

/// Off the web there is no browser to watch.
abstract final class BrowserMicrophone {
  static Future<T> watch<T>(
    Future<T> Function() start, {
    required Duration startTimeout,
    required VoidCallback onLost,
  }) => start();
}
