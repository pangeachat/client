import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:path/path.dart' as path_lib;
import 'package:path_provider/path_provider.dart';
import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// A recording held where the send path can read it by its path: a temp file,
/// or on web, which has no files, a blob URL.
abstract final class WavTempFile {
  static Future<String> write(Uint8List wav) async {
    if (kIsWeb) {
      final blob = html.Blob(<Uint8List>[wav], 'audio/wav');
      return html.Url.createObjectUrlFromBlob(blob);
    }
    final dir = await getTemporaryDirectory();
    final name = 'stt_stream_${DateTime.now().microsecondsSinceEpoch}.wav';
    final file = File(path_lib.join(dir.path, name));
    await file.writeAsBytes(wav);
    return file.path;
  }

  /// Never throws: a file left behind costs the learner nothing.
  static Future<void> delete(String path) async {
    try {
      if (kIsWeb) {
        html.Url.revokeObjectUrl(path);
        return;
      }
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }
}
