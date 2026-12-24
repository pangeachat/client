import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

const _passwordStorageKey = 'database_password';

Future<String?> getDatabaseCipher() async {
  String? password;

  try {
    // #Pangea
    // mogol/flutter_secure_storage#532
    // mogol/flutter_secure_storage#524
    // Pangea#
    const secureStorage = FlutterSecureStorage(
      // #Pangea
      iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      // Pangea#
    );
    // #Pangea
    await secureStorage.read(key: _passwordStorageKey);
    // Pangea#
    final containsEncryptionKey =
        await secureStorage.read(key: _passwordStorageKey) != null;
    if (!containsEncryptionKey) {
      final rng = Random.secure();
      final list = Uint8List(32);
      list.setAll(0, Iterable.generate(list.length, (i) => rng.nextInt(256)));
      final newPassword = base64UrlEncode(list);
      await secureStorage.write(key: _passwordStorageKey, value: newPassword);
    }
    // workaround for if we just wrote to the key and it still doesn't exist
    password = await secureStorage.read(key: _passwordStorageKey);
    if (password == null) {
      throw MissingPluginException(
        // #Pangea
        "password is null after storing new password",
        // Pangea#
      );
    }
  } on MissingPluginException catch (e) {
    // silent-ok: clean-up of a key that is unusable; the cause is reported below.
    const FlutterSecureStorage()
        .delete(key: _passwordStorageKey)
        .catchError((_) {});
    Logs().w('Database encryption is not supported on this platform', e);
    _reportNoEncryption(e, StackTrace.current, 'missing_plugin');
    _sendNoEncryptionWarning(e);
  } catch (e, s) {
    // silent-ok: clean-up of a key that is unusable; the cause is reported below.
    const FlutterSecureStorage()
        .delete(key: _passwordStorageKey)
        .catchError((_) {});
    Logs().w('Unable to init database encryption', e, s);
    _reportNoEncryption(e, s, 'secure_storage_failed');
    _sendNoEncryptionWarning(e);
  }

  return password;
}

/// The database opens without encryption after this, and nothing on screen
/// says so, so the team is told. Once per session: every account's database
/// reads the key.
void _reportNoEncryption(Object e, StackTrace s, String reason) =>
    ErrorHandler.logErrorOnce(
      key: 'database-cipher-unavailable',
      e: e,
      s: s,
      data: {'reason': reason},
    );

void _sendNoEncryptionWarning(Object exception) async {
  final isStored = AppSettings.noEncryptionWarningShown.value;

  if (isStored == true) return;

  // #Pangea
  // final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
  // ClientManager.sendInitNotification(
  //   l10n.noDatabaseEncryption,
  //   exception.toString(),
  // );
  // Pangea#

  await AppSettings.noEncryptionWarningShown.setItem(true);
}
