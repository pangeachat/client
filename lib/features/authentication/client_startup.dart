import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/authentication/device_storage_check.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/utils/init_with_restore.dart';

/// Starts the stored accounts' clients at launch, each from its database, or
/// from its session backup when that fails (session-lifetime.instructions.md).
///
/// A database the SDK fails to start from is unusable afterwards: the SDK
/// clears it, and when the device cannot write even that, deletes and closes
/// it. So a restore runs on a new client with a newly opened database
/// (#9721). When there is nothing to restore, the signed-out client the app
/// gets is a new one too.
class ClientStartup {
  /// Makes a client with a newly opened database. Throws when the database
  /// cannot be opened. Calls `onDatabaseDeleted` when it deleted a database
  /// file it could not open before opening a new one.
  final Future<Client> Function(
    String clientName,
    void Function() onDatabaseDeleted,
  )
  createClient;

  final Future<SessionBackup?> Function(String clientName) readSessionBackup;

  /// Throws when the device cannot save data where the database is.
  final Future<void> Function() checkStorage;

  /// The accounts whose database file was deleted while this startup opened
  /// it: the new one reads as signed out though the session was never ended.
  final _deletedDatabases = <String>{};

  ClientStartup({
    required this.createClient,
    this.readSessionBackup = InitWithRestoreExtension.readSessionBackup,
    this.checkStorage = DeviceStorageCheck.ensureWritable,
  });

  /// Starts a client for each of [clientNames]. [restoreFromBackup] names the
  /// accounts whose database an earlier try may have emptied.
  ///
  /// Throws [DeviceStorageException] when the device's storage stops one,
  /// after reporting it and disposing the clients already started.
  Future<List<Client>> startAll(
    Iterable<String> clientNames, {
    Set<String> restoreFromBackup = const {},
  }) async {
    final clients = <Client>[];
    for (final clientName in clientNames) {
      try {
        clients.add(
          await _start(
            clientName,
            sessionMayBeLost: restoreFromBackup.contains(clientName),
          ),
        );
      } on DeviceStorageException catch (failure) {
        await Future.wait(clients.map(_close));
        final combined = DeviceStorageException(
          failure.error,
          failure.stackTrace,
          outOfSpace: failure.outOfSpace,
          clientNamesToRestore: {
            ...restoreFromBackup,
            ...failure.clientNamesToRestore,
          },
        );
        // Once per app session: each try on the storage screen meets the
        // same failure until the learner fixes it.
        ErrorHandler.logErrorOnce(
          key:
              'device_storage:${combined.reportData['cause_type']}:'
              '${combined.outOfSpace}',
          e: combined,
          s: combined.stackTrace,
          data: {'client_name': clientName},
        );
        throw combined;
      }
    }
    return clients;
  }

  Future<Client> _start(
    String clientName, {
    required bool sessionMayBeLost,
  }) async {
    await _checkStorage(clientName, sessionMayBeLost: sessionMayBeLost);
    final client = await _open(clientName);
    try {
      await client.initFromDatabase();
    } catch (e, s) {
      return _afterFailedInit(client, e, s);
    }
    if (client.isLogged()) return client;
    if (!sessionMayBeLost && !_deletedDatabases.contains(clientName)) {
      return client;
    }
    final backup = await _readBackup(client);
    return backup == null ? client : _restore(client, backup);
  }

  Future<void> _checkStorage(
    String clientName, {
    required bool sessionMayBeLost,
  }) async {
    try {
      await checkStorage();
    } catch (e, s) {
      throw await _failure(
        e,
        s,
        clientName,
        sessionMayBeLost: sessionMayBeLost,
      );
    }
  }

  Future<Client> _open(String clientName) async {
    try {
      return await createClient(
        clientName,
        () => _deletedDatabases.add(clientName),
      );
    } catch (e, s) {
      // The database builder deletes a database file it cannot open.
      throw await _failure(e, s, clientName, sessionMayBeLost: true);
    }
  }

  Future<Client> _afterFailedInit(
    Client client,
    Object error,
    StackTrace stackTrace,
  ) async {
    // Reported here because a restore that works hides the failure; once per
    // app session, since a try on the storage screen can meet it again.
    ErrorHandler.logErrorOnce(
      key: 'client_init_failed:${client.clientName}',
      e: _InitFailure(error),
      cause: error,
      s: stackTrace,
      data: {'client_name': client.clientName, 'reason': 'init_failed'},
    );
    final backup = await _readBackup(client);
    if (backup != null) return _restore(client, backup);
    await client.dispose();
    if (!DeviceStorageCheck.isStorageError(error)) {
      return _open(client.clientName);
    }
    throw await _failure(
      error,
      stackTrace,
      client.clientName,
      sessionMayBeLost: false,
    );
  }

  Future<SessionBackup?> _readBackup(Client client) async {
    try {
      return await readSessionBackup(client.clientName);
    } catch (e, s) {
      await client.dispose();
      throw await _failure(e, s, client.clientName, sessionMayBeLost: true);
    }
  }

  Future<Client> _restore(Client failed, SessionBackup backup) async {
    await failed.dispose();
    final client = await _open(failed.clientName);
    try {
      await client.initFromSessionBackup(backup);
      return client;
    } catch (e, s) {
      await client.dispose();
      if (DeviceStorageCheck.isStorageError(e)) {
        throw await _failure(e, s, client.clientName, sessionMayBeLost: true);
      }
      ErrorHandler.logError(
        e: _InitFailure(e),
        cause: e,
        s: s,
        data: {
          'client_name': client.clientName,
          'reason': 'restore_from_backup_failed',
        },
      );
      return _open(client.clientName);
    }
  }

  /// Closes a client that started. The reads its start began must finish
  /// first: closing the database under them fails each one.
  Future<void> _close(Client client) async {
    try {
      await Future.wait(
        [
          client.userDeviceKeysLoading,
          client.roomsLoading,
          client.accountDataLoading,
          client.wellKnownLoading,
        ].nonNulls,
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'client_name': client.clientName, 'reason': 'load_failed'},
      );
    }
    await client.dispose();
  }

  Future<DeviceStorageException> _failure(
    Object error,
    StackTrace stackTrace,
    String clientName, {
    required bool sessionMayBeLost,
  }) async => DeviceStorageException(
    error,
    stackTrace,
    outOfSpace: await DeviceStorageCheck.isOutOfSpace(
      error,
      check: checkStorage,
    ),
    clientNamesToRestore: {if (sessionMayBeLost) clientName},
  );
}

/// Sent to Sentry in place of a client's failure to start. The failure's own
/// text can quote the statement that failed with the values it was saving,
/// the access token among them.
class _InitFailure implements SelfDescribingError {
  final Object cause;

  const _InitFailure(this.cause);

  @override
  Map<String, dynamic> get reportData => DeviceStorageCheck.reportDataOf(cause);

  @override
  SentryLevel? get reportLevel => null;

  @override
  String toString() => 'A stored account failed to start';
}
