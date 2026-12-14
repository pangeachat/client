import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;

import 'package:opus_codec_dart/opus_codec_dart.dart';

/// Runs [work] with libopus loaded, off the main isolate: a whole call takes
/// seconds to encode, and it runs while the app saves the call. The library
/// is opened in that isolate directly (the plugin's own loader is not
/// registered there): built into the app on iOS, `libopus.so` on Android.
Future<T> runWithOpus<T>(
  Future<T> Function(Future<void> Function() yieldNow) work,
) => compute((_) async {
  initOpus(
    Platform.isIOS || Platform.isMacOS
        ? DynamicLibrary.process()
        : DynamicLibrary.open('libopus.so'),
  );
  return work(() async {});
}, null);
