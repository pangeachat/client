import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/utils/init_with_restore.dart';

void main() {
  final backup = SessionBackup(
    olmAccount: 'pickled',
    accessToken: 'access',
    refreshToken: 'refresh',
    accessTokenExpiresAt: DateTime.fromMillisecondsSinceEpoch(1893456000000),
    userId: '@test:fakeServer.notExisting',
    homeserver: 'https://fakeserver.notexisting',
    deviceId: 'GHTYAJCE',
    deviceName: 'phone',
  );

  test('keeps the refresh token and when the access token expires', () {
    final read = SessionBackup.fromJsonString(backup.toString());

    expect(read.refreshToken, backup.refreshToken);
    expect(read.accessTokenExpiresAt, backup.accessTokenExpiresAt);
    expect(read.accessToken, backup.accessToken);
    expect(read.olmAccount, backup.olmAccount);
    expect(read.userId, backup.userId);
    expect(read.homeserver, backup.homeserver);
    expect(read.deviceId, backup.deviceId);
    expect(read.deviceName, backup.deviceName);
  });

  test('reads a backup written before it kept the refresh token', () {
    final read = SessionBackup.fromJsonString(
      jsonEncode({
        'olm_account': null,
        'access_token': 'access',
        'user_id': '@test:fakeServer.notExisting',
        'homeserver': 'https://fakeserver.notexisting',
        'device_id': 'GHTYAJCE',
      }),
    );

    expect(read.accessToken, 'access');
    expect(read.refreshToken, isNull);
    expect(read.accessTokenExpiresAt, isNull);
  });

  test(
    'takes the refresh token of a running session from its database',
    () async {
      sqfliteFfiInit();
      final client = Client(
        'session_backup_test',
        httpClient: FakeMatrixApi(),
        database: await MatrixSdkDatabase.init(
          'session_backup_test',
          database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
          sqfliteFactory: databaseFactoryFfi,
        ),
      );
      await client.initFromSessionBackup(backup);
      addTearDown(() async {
        await client.roomsLoading;
        await client.accountDataLoading;
        await client.userDeviceKeysLoading;
        await client.wellKnownLoading;
        await client.dispose();
      });

      final current = await client.currentSessionBackup();

      expect(current?.accessToken, backup.accessToken);
      expect(current?.refreshToken, backup.refreshToken);
      expect(current?.accessTokenExpiresAt, backup.accessTokenExpiresAt);
      expect(current?.deviceId, backup.deviceId);
    },
  );
}
