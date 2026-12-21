import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/notifications/nse_session.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';

class SessionBackup {
  final String? olmAccount;
  final String accessToken;

  /// Null in a backup written before the refresh token was kept (#9721). A
  /// session restored without one ends when its access token expires.
  final String? refreshToken;
  final DateTime? accessTokenExpiresAt;
  final String userId;
  final String homeserver;
  final String? deviceId;
  final String? deviceName;

  const SessionBackup({
    required this.olmAccount,
    required this.accessToken,
    this.refreshToken,
    this.accessTokenExpiresAt,
    required this.userId,
    required this.homeserver,
    required this.deviceId,
    this.deviceName,
  });

  factory SessionBackup.fromJsonString(String json) =>
      SessionBackup.fromJson(jsonDecode(json));

  factory SessionBackup.fromJson(Map<String, dynamic> json) {
    final expiresAtMs = json['token_expires_at'] as int?;
    return SessionBackup(
      olmAccount: json['olm_account'],
      accessToken: json['access_token'],
      refreshToken: json['refresh_token'],
      accessTokenExpiresAt: expiresAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresAtMs),
      userId: json['user_id'],
      homeserver: json['homeserver'],
      deviceId: json['device_id'],
      deviceName: json['device_name'],
    );
  }

  Map<String, dynamic> toJson() => {
    'olm_account': olmAccount,
    'access_token': accessToken,
    if (refreshToken != null) 'refresh_token': refreshToken,
    if (accessTokenExpiresAt != null)
      'token_expires_at': accessTokenExpiresAt!.millisecondsSinceEpoch,
    'user_id': userId,
    'homeserver': homeserver,
    'device_id': deviceId,
    if (deviceName != null) 'device_name': deviceName,
  };

  @override
  String toString() => jsonEncode(toJson());
}

/// A stored session backup that does not parse. Carries only the parse
/// error's type, because the error's own text can quote the backup, tokens
/// included.
class _UnreadableSessionBackup implements Exception {
  final Type parseError;

  const _UnreadableSessionBackup(this.parseError);

  @override
  String toString() => 'The stored session backup does not parse ($parseError)';
}

extension InitWithRestoreExtension on Client {
  /// The keychain store for the session backup. Backups are written every time
  /// a client becomes logged in (see [storeSessionBackup]), including iOS
  /// background launches (push, prewarming) while the device is locked, where
  /// the plugin default accessibility
  /// (`kSecAttrAccessibleWhenUnlocked`) makes the item unreachable and the
  /// write fails with `errSecInteractionNotAllowed` (-25308, Sentry
  /// CLIENT-4ZN). `first_unlock` keeps it reachable after the first unlock
  /// since boot — the same level the database cipher uses. Both the write and
  /// the delete go through this one instance: the plugin filters deletes by
  /// accessibility, so a mismatched delete would leave the backup behind.
  static const sessionBackupStorage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static String sessionBackupKey(String clientName) =>
      '${AppSettings.applicationName.value}_session_backup_$clientName';

  static FlutterSecureStorage? get _storage =>
      PlatformInfos.isMobile || PlatformInfos.isLinux
      ? sessionBackupStorage
      : null;

  static Future<void> deleteSessionBackup(String clientName) async {
    await _storage?.delete(key: sessionBackupKey(clientName));
  }

  /// The session backup stored for [clientName]: null when there is none, or
  /// on a platform that keeps none (web, macOS, Windows). Throws when the
  /// keychain cannot be read.
  ///
  /// A backup that does not parse can never restore a session, so it is
  /// reported, deleted and treated as none.
  static Future<SessionBackup?> readSessionBackup(String clientName) async {
    final storage = _storage;
    if (storage == null) return null;
    final json = await storage.read(key: sessionBackupKey(clientName));
    if (json == null) return null;
    try {
      return SessionBackup.fromJsonString(json);
    } catch (e, s) {
      ErrorHandler.logError(
        e: _UnreadableSessionBackup(e.runtimeType),
        s: s,
        data: {'client_name': clientName},
      );
      await deleteSessionBackup(clientName);
      return null;
    }
  }

  /// This session as [storeSessionBackup] saves it, or null while signed out.
  ///
  /// The refresh token is read from the database, since the client does not
  /// hold it. Without it, a restored session would end within a day: access
  /// tokens last 24 hours (session-lifetime.instructions.md).
  Future<SessionBackup?> currentSessionBackup() async {
    final accessToken = this.accessToken;
    final homeserver = this.homeserver?.toString();
    final deviceId = deviceID;
    final userId = userID;
    if (accessToken == null ||
        homeserver == null ||
        deviceId == null ||
        userId == null) {
      return null;
    }
    final stored = await database.getClient(clientName);
    return SessionBackup(
      olmAccount: encryption?.pickledOlmAccount,
      accessToken: accessToken,
      refreshToken: stored?.tryGet<String>('refresh_token'),
      accessTokenExpiresAt: accessTokenExpiresAt,
      deviceId: deviceId,
      homeserver: homeserver,
      deviceName: deviceName,
      userId: userId,
    );
  }

  /// Writes this session to the backup [initFromSessionBackup] restores from,
  /// which is also what a push handled while the app is closed authenticates
  /// with.
  ///
  /// [ClientManager.createClient] calls this every time the client becomes
  /// logged in: the end of init, a fresh login, and every access token
  /// refresh. Writing it only at startup left a token that expired within a
  /// day, because refresh tokens are in use and the server's access token
  /// lifetime is 24 hours.
  ///
  /// The iOS notification service extension gets the same token here, for the
  /// same reason: it fetches avatars while the app is not running.
  ///
  /// A write can fail before the first unlock since boot. That is a transient
  /// the next write retries, so it is reported as a warning and never thrown.
  Future<void> storeSessionBackup() async {
    final storage = _storage;
    if (storage == null) return;
    final SessionBackup? backup;
    try {
      backup = await currentSessionBackup();
    } catch (e, s) {
      // Once per app session: a try on the storage screen closes the
      // databases of accounts already started, under this read.
      ErrorHandler.logErrorOnce(
        key: 'session_unreadable:$clientName',
        e: e,
        s: s,
        data: {'client_name': clientName, 'reason': 'session_unreadable'},
        level: SentryLevel.warning,
      );
      return;
    }
    if (backup == null) return;
    Logs().v('Store session in backup');
    try {
      await storage.write(
        key: sessionBackupKey(clientName),
        value: backup.toString(),
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'client_name': clientName},
        level: SentryLevel.warning,
      );
    }
    await NseSession.store(
      accessToken: backup.accessToken,
      homeserver: backup.homeserver,
    );
    if (PlatformInfos.isIOS) await NseSession.saveBotPicture(this);
  }

  /// Starts this client from the session stored in its database.
  Future<void> initFromDatabase() =>
      init(waitForFirstSync: false, waitUntilLoadCompletedLoaded: false);

  /// Starts this client from [backup]. Its database must hold no session:
  /// one the SDK failed to start from is unusable afterwards, so the caller
  /// opens a new one (see [ClientStartup]).
  Future<void> initFromSessionBackup(SessionBackup backup) => init(
    newToken: backup.accessToken,
    newTokenExpiresAt: backup.accessTokenExpiresAt,
    newRefreshToken: backup.refreshToken,
    newOlmAccount: backup.olmAccount,
    newDeviceID: backup.deviceId,
    newDeviceName: backup.deviceName,
    newHomeserver: Uri.tryParse(backup.homeserver),
    newUserID: backup.userId,
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: false,
  );
}
