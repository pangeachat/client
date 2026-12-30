import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/authentication/client_startup.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/features/authentication/server_sign_out_report.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/init_with_restore.dart';
import '../../pangea/sentry_capture_harness.dart';

/// #9721: an iPhone out of storage started signed out, though the server
/// never ended the session. The database could not save the session at
/// launch, so the SDK cleared it, deleted it and closed it, and the restore
/// from the session backup then ran on that closed database.
///
/// These tests make the database refuse writes the way a full disk does:
/// SQLite's `query_only` makes every write fail while reads still work.
void main() {
  const clientName = 'client_startup_test';
  final backup = SessionBackup(
    olmAccount: null,
    accessToken: 'backup_access_token',
    refreshToken: 'backup_refresh_token',
    accessTokenExpiresAt: DateTime.fromMillisecondsSinceEpoch(1893456000000),
    userId: '@test:fakeServer.notExisting',
    homeserver: 'https://fakeserver.notexisting',
    deviceId: 'GHTYAJCE',
    deviceName: 'phone',
  );
  const noSpace = FileSystemException(
    'Cannot write file',
    '/library/.device_storage_check',
    OSError('No space left on device', 28),
  );

  /// Closes [client] once the reads its start began have finished, as the
  /// app's own start waits for them.
  Future<void> close(Client client) async {
    await Future.wait(
      [
        client.userDeviceKeysLoading,
        client.roomsLoading,
        client.accountDataLoading,
        client.wellKnownLoading,
      ].nonNulls,
    );
    await client.dispose();
  }

  late Directory directory;
  late List<Database> openedDatabases;
  late List<Client> openedClients;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('client_startup');
    openedDatabases = [];
    openedClients = [];
  });

  tearDown(() async {
    for (final client in openedClients) {
      await close(client);
    }
    await directory.delete(recursive: true);
  });

  /// A client on the database file [name] keeps, as the app's database
  /// builder opens it.
  Future<Client> openClient(String name, {bool writable = true}) async {
    final database = await databaseFactoryFfi.openDatabase(
      join(directory.path, '$name.sqlite'),
    );
    openedDatabases.add(database);
    final client = Client(
      name,
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        name,
        database: database,
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    if (!writable) await database.execute('PRAGMA query_only = 1');
    openedClients.add(client);
    return client;
  }

  /// Leaves [backup]'s session in [name]'s database, as a past launch did.
  Future<void> storeSession(String name) async {
    final client = await openClient(name);
    await client.initFromSessionBackup(backup);
    await close(client);
  }

  Future<String?> storedRefreshToken(Client client) async =>
      (await client.database.getClient(client.clientName))?['refresh_token'];

  Future<void> noStorageProblem() async {}

  test(
    'restores the session onto a new database when the stored one cannot be written',
    () async {
      await storeSession(clientName);
      var opens = 0;
      final startup = ClientStartup(
        createClient: (name, _) => openClient(name, writable: ++opens > 1),
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );

      final client = (await startup.startAll([clientName])).single;

      expect(opens, 2, reason: 'the restore needs a newly opened database');
      expect(client, same(openedClients.last));
      expect(client.isLogged(), isTrue);
      expect(client.userID, backup.userId);
      expect(client.accessToken, backup.accessToken);
      expect(
        await storedRefreshToken(client),
        backup.refreshToken,
        reason: 'without it the session ends when the access token expires',
      );
    },
  );

  test(
    'a stored session starts from its database without the backup',
    () async {
      await storeSession(clientName);
      final startup = ClientStartup(
        createClient: (name, _) => openClient(name),
        readSessionBackup: (_) => throw StateError('the backup was read'),
        checkStorage: noStorageProblem,
      );

      final client = (await startup.startAll(
        [clientName],
        restoreFromBackup: {clientName},
      )).single;

      expect(client.isLogged(), isTrue);
      expect(openedClients, hasLength(2));
    },
  );

  test(
    'a device that cannot save a file stops startup before the database opens',
    () async {
      await storeSession(clientName);
      var opens = 0;
      final startup = ClientStartup(
        createClient: (name, _) {
          opens++;
          return openClient(name);
        },
        readSessionBackup: (_) async => backup,
        checkStorage: () => throw noSpace,
      );

      await expectLater(
        startup.startAll([clientName]),
        throwsA(
          isA<DeviceStorageException>()
              .having((f) => f.outOfSpace, 'outOfSpace', isTrue)
              .having((f) => f.clientNamesToRestore, 'restore', isEmpty),
        ),
      );
      expect(opens, 0);

      final client = await openClient(clientName);
      await client.initFromDatabase();
      expect(
        client.accessToken,
        backup.accessToken,
        reason: 'the stored session must be untouched',
      );
    },
  );

  test('a failure met again by the next try is reported once', () async {
    ErrorHandler.resetReportedOnceKeysForTest();
    final startup = ClientStartup(
      createClient: (name, _) => openClient(name),
      readSessionBackup: (_) async => backup,
      checkStorage: () => throw noSpace,
    );

    for (var i = 0; i < 2; i++) {
      await expectLater(
        startup.startAll([clientName]),
        throwsA(isA<DeviceStorageException>()),
      );
    }

    expect(
      ErrorHandler.reportedOnceKeysForTest.where(
        (key) => key.startsWith('device_storage'),
      ),
      hasLength(1),
    );
  });

  test(
    'a database that cannot be opened is restored from the backup on the next try',
    () async {
      final failing = ClientStartup(
        createClient: (_, _) => throw noSpace,
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );
      final failure = await failing
          .startAll([clientName])
          .then<DeviceStorageException?>(
            (_) => null,
            onError: (Object e) => e as DeviceStorageException,
          );
      expect(failure?.outOfSpace, isTrue);
      expect(failure?.clientNamesToRestore, {clientName});

      final retry = ClientStartup(
        createClient: (name, _) => openClient(name),
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );
      final client = (await retry.startAll([
        clientName,
      ], restoreFromBackup: failure!.clientNamesToRestore)).single;

      expect(client.isLogged(), isTrue);
      expect(await storedRefreshToken(client), backup.refreshToken);
    },
  );

  test(
    'when the restore cannot be written either, the next try restores',
    () async {
      await storeSession(clientName);
      final failing = ClientStartup(
        createClient: (name, _) => openClient(name, writable: false),
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );
      final failure = await failing
          .startAll([clientName])
          .then<DeviceStorageException?>(
            (_) => null,
            onError: (Object e) => e as DeviceStorageException,
          );
      expect(failure?.outOfSpace, isFalse);
      expect(failure?.clientNamesToRestore, {clientName});
      expect(
        openedDatabases.skip(1).every((database) => !database.isOpen),
        isTrue,
        reason: 'a client that failed is closed, not handed to the app',
      );

      final retry = ClientStartup(
        createClient: (name, _) => openClient(name),
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );
      final client = (await retry.startAll([
        clientName,
      ], restoreFromBackup: failure!.clientNamesToRestore)).single;

      expect(client.isLogged(), isTrue);
      expect(client.userID, backup.userId);
    },
  );

  test(
    'a keychain that cannot be read keeps the account for the next try',
    () async {
      await storeSession(clientName);
      var opens = 0;
      final startup = ClientStartup(
        createClient: (name, _) => openClient(name, writable: ++opens > 1),
        readSessionBackup: (_) =>
            throw PlatformException(code: '-25291', message: 'No keychain'),
        checkStorage: noStorageProblem,
      );

      await expectLater(
        startup.startAll([clientName]),
        throwsA(
          isA<DeviceStorageException>().having(
            (f) => f.clientNamesToRestore,
            'restore',
            {clientName},
          ),
        ),
      );
    },
  );

  test(
    'an init failure with no backup and nothing wrong with storage leaves the account signed out',
    () async {
      await storeSession(clientName);
      final startup = ClientStartup(
        createClient: (name, _) => openClient(name),
        readSessionBackup: (_) async => null,
        checkStorage: noStorageProblem,
      );
      // A stored homeserver address that cannot be parsed fails init for a
      // reason that has nothing to do with storage.
      final database = await databaseFactoryFfi.openDatabase(
        join(directory.path, '$clientName.sqlite'),
      );
      await database.rawUpdate(
        "UPDATE box_client SET v = ':' WHERE k = 'homeserver_url'",
      );
      await database.close();

      final client = (await startup.startAll([clientName])).single;

      expect(client.isLogged(), isFalse);
    },
  );

  test(
    'an init failure that closes its database leaves the app a client it can use',
    () async {
      await storeSession(clientName);
      final database = await databaseFactoryFfi.openDatabase(
        join(directory.path, '$clientName.sqlite'),
      );
      await database.rawUpdate(
        "UPDATE box_client SET v = ':' WHERE k = 'homeserver_url'",
      );
      await database.close();
      var opens = 0;
      final startup = ClientStartup(
        // The SDK cannot empty a database that refuses writes, so it deletes
        // and closes it.
        createClient: (name, _) => openClient(name, writable: ++opens > 1),
        readSessionBackup: (_) async => null,
        checkStorage: noStorageProblem,
      );

      final client = (await startup.startAll([clientName])).single;

      expect(client.isLogged(), isFalse);
      expect(
        await client.database.getClient(clientName),
        isNull,
        reason: 'the app signs in again on this database',
      );
    },
  );

  test(
    'an init failure reaches Sentry without the statement that failed',
    () async {
      final sentry = SentryCaptureHarness();
      await sentry.init();
      addTearDown(sentry.close);
      ErrorHandler.resetReportedOnceKeysForTest();
      await storeSession(clientName);
      var opens = 0;
      final startup = ClientStartup(
        createClient: (name, _) => openClient(name, writable: ++opens > 1),
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );

      late Future<List<Client>> started;
      final event = await sentry.capture(
        () => started = startup.startAll([clientName]),
      );
      await started;

      final reported = [
        event.throwable.toString(),
        ...?event.exceptions?.map((exception) => exception.value),
        ...?event.breadcrumbs?.map((breadcrumb) => breadcrumb.data.toString()),
      ].join('\n');
      // A database error quotes the statement that failed and the values it
      // was saving, the access token among them.
      expect(reported, isNot(contains('Causing statement')));
      expect(reported, isNot(contains("sql '")));
      expect(reported, contains('result_code'));
    },
  );

  test(
    'a database the builder deleted and opened anew is restored from the backup',
    () async {
      final startup = ClientStartup(
        // The builder could not open the stored file, deleted it and opened
        // an empty one in its place.
        createClient: (name, onDatabaseDeleted) {
          onDatabaseDeleted();
          return openClient(name);
        },
        readSessionBackup: (_) async => backup,
        checkStorage: noStorageProblem,
      );

      final client = (await startup.startAll([clientName])).single;

      expect(client.isLogged(), isTrue);
      expect(client.userID, backup.userId);
    },
  );

  test('a failed start sends no raw error to the zone', () async {
    await storeSession(clientName);
    final uncaught = <Object>[];
    var opens = 0;
    final startup = ClientStartup(
      createClient: (name, _) async {
        final client = await openClient(name, writable: ++opens > 1);
        client.watchServerSignOut();
        return client;
      },
      readSessionBackup: (_) async => backup,
      checkStorage: noStorageProblem,
    );

    final client = await runZonedGuarded(
      () async => (await startup.startAll([clientName])).single,
      (error, _) => uncaught.add(error),
    );
    await pumpEventQueue();

    expect(client?.isLogged(), isTrue);
    expect(
      uncaught,
      isEmpty,
      reason: 'a SQLite error quotes the values it was saving',
    );
  });

  test('accounts already started are closed when a later one fails', () async {
    var checks = 0;
    final startup = ClientStartup(
      createClient: (name, _) => openClient(name),
      readSessionBackup: (_) async => null,
      checkStorage: () async {
        if (++checks > 1) throw noSpace;
      },
    );

    await expectLater(
      startup.startAll(['first', 'second'], restoreFromBackup: {'first'}),
      throwsA(
        isA<DeviceStorageException>().having(
          (f) => f.clientNamesToRestore,
          'restore',
          {'first'},
        ),
      ),
    );
    expect(openedDatabases.single.isOpen, isFalse);
  });
}
