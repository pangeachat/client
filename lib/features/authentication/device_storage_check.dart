// ignore_for_file: implementation_imports

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:matrix/src/utils/client_init_exception.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';

/// Whether the device can save data where the Matrix database is, and what a
/// startup failure says about the device's storage.
class DeviceStorageCheck {
  /// More than the database writes to save a session, its journal included.
  static const int _testFileBytes = 64 * 1024;

  static const String _testFileName = '.device_storage_check';

  /// `ENOSPC`, the same number on Android and iOS.
  static const int _noSpaceErrorCode = 28;

  /// `SQLITE_FULL`.
  static const int _databaseFullResultCode = 13;

  /// Throws when the device cannot save a small file beside the database.
  ///
  /// Startup runs this before it opens the database. The SDK clears the
  /// database, stored session included, when a write fails while a client
  /// starts, and the database builder deletes a file it cannot open (#9721).
  /// Does nothing on web, where the database is not a file.
  static Future<void> ensureWritable() async {
    if (kIsWeb) return;
    final directory = await matrixDatabaseDirectory();
    final file = File(join(directory.path, _testFileName));
    await file.writeAsBytes(Uint8List(_testFileBytes), flush: true);
    await file.delete();
  }

  /// Whether [error] comes from the device's storage: the database, a file or
  /// the keychain.
  static bool isStorageError(Object error) {
    final cause = unwrap(error);
    return cause is DatabaseException ||
        cause is RedactedDatabaseException ||
        cause is FileSystemException ||
        cause is PlatformException;
  }

  /// Whether the device is out of space: [error] says so, or else [check]
  /// fails for want of space.
  static Future<bool> isOutOfSpace(
    Object error, {
    Future<void> Function() check = ensureWritable,
  }) async {
    if (_isNoSpace(error)) return true;
    try {
      await check();
      return false;
    } catch (checkError) {
      // silent-ok: the answer only picks the text the learner reads. The
      // caller reports [error].
      return _isNoSpace(checkError);
    }
  }

  /// The error the SDK's [ClientInitException] stands in for, else [error].
  static Object unwrap(Object error) =>
      error is ClientInitException ? error.originalException : error;

  /// [error]'s kind and codes, for a report. Never its text: a database
  /// error quotes the statement that failed with the values it was saving,
  /// the access token among them.
  static Map<String, Object?> reportDataOf(Object error) {
    final cause = unwrap(error);
    return {
      'cause_type': cause.runtimeType.toString(),
      if (cause is DatabaseException) 'result_code': cause.getResultCode(),
      if (cause is FileSystemException)
        'os_error_code': cause.osError?.errorCode,
    };
  }

  static bool _isNoSpace(Object error) {
    final cause = unwrap(error);
    return (cause is FileSystemException &&
            cause.osError?.errorCode == _noSpaceErrorCode) ||
        (cause is DatabaseException &&
            cause.getResultCode() == _databaseFullResultCode);
  }
}
