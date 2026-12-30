// ignore_for_file: implementation_imports

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/src/utils/client_init_exception.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/authentication/device_storage_check.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const noSpace = FileSystemException(
    'Cannot write file',
    '/library/.device_storage_check',
    OSError('No space left on device', 28),
  );
  const noPermission = FileSystemException(
    'Cannot write file',
    '/library/.device_storage_check',
    OSError('Permission denied', 13),
  );

  late Directory databaseDirectory;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    databaseDirectory = await Directory.systemTemp.createTemp('device_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => databaseDirectory.path,
        );
  });

  tearDown(() async {
    if (await databaseDirectory.exists()) {
      await databaseDirectory.delete(recursive: true);
    }
  });

  /// A real `SQLITE_FULL`: SQLite's page limit makes the database full the
  /// way a full disk does.
  Future<DatabaseException> databaseFull() async {
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
    );
    addTearDown(database.close);
    await database.execute('CREATE TABLE t (x BLOB)');
    final pages = await database.rawQuery('PRAGMA page_count');
    await database.execute(
      'PRAGMA max_page_count = ${pages.first.values.first}',
    );
    try {
      await database.insert('t', {'x': Uint8List(64 * 1024)});
    } on DatabaseException catch (e) {
      return e;
    }
    fail('the insert should not fit');
  }

  Future<void> writable() async {}

  group('ensureWritable', () {
    test('saves a test file beside the database and removes it', () async {
      await DeviceStorageCheck.ensureWritable();

      expect(databaseDirectory.listSync(), isEmpty);
    });

    test('throws when the file cannot be saved', () async {
      await databaseDirectory.delete(recursive: true);

      await expectLater(
        DeviceStorageCheck.ensureWritable(),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('isOutOfSpace', () {
    test('a file that cannot be saved for want of space', () async {
      expect(
        await DeviceStorageCheck.isOutOfSpace(noSpace, check: writable),
        isTrue,
      );
    });

    test('a full database, as the SDK reports it', () async {
      final error = ClientInitException(await databaseFull());

      expect(
        await DeviceStorageCheck.isOutOfSpace(error, check: writable),
        isTrue,
      );
    });

    test('any other failure, when the device can still save a file', () async {
      expect(
        await DeviceStorageCheck.isOutOfSpace(noPermission, check: writable),
        isFalse,
      );
    });

    test(
      'any other failure, when the device cannot save a file for want of space',
      () async {
        expect(
          await DeviceStorageCheck.isOutOfSpace(
            Exception('database_closed'),
            check: () => throw noSpace,
          ),
          isTrue,
        );
      },
    );
  });

  group('isStorageError', () {
    test('the database, a file and the keychain', () async {
      expect(
        DeviceStorageCheck.isStorageError(
          ClientInitException(await databaseFull()),
        ),
        isTrue,
      );
      expect(DeviceStorageCheck.isStorageError(noPermission), isTrue);
      expect(
        DeviceStorageCheck.isStorageError(PlatformException(code: '-25291')),
        isTrue,
      );
    });

    test('not anything else', () {
      expect(
        DeviceStorageCheck.isStorageError(
          ClientInitException(const FormatException('Invalid empty scheme')),
        ),
        isFalse,
      );
    });
  });

  test(
    'the report carries the failure kind and codes, never its text',
    () async {
      final full = await databaseFull();
      final failure = DeviceStorageException(
        ClientInitException(full),
        StackTrace.empty,
        outOfSpace: true,
        clientNamesToRestore: const {'client'},
      );

      expect(failure.reportData, {
        'cause_type': full.runtimeType.toString(),
        'result_code': 13,
        'out_of_space': true,
        'restore_from_backup': true,
      });
      expect(failure.toString(), isNot(contains('INSERT')));
    },
  );

  test('a test file left from an earlier check does not block one', () async {
    File(
      join(databaseDirectory.path, '.device_storage_check'),
    ).writeAsStringSync('left over');

    await DeviceStorageCheck.ensureWritable();

    expect(databaseDirectory.listSync(), isEmpty);
  });
}
