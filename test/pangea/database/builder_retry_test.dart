import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import '../../utils/store_open_counter.dart';

/// The builder deletes the database file on a failed open and then retries
/// once, because that cleanup is what used to make the *next* app launch
/// succeed while the current one died (CLIENT-9FB, #8658).
///
/// What matters is the count: exactly two attempts. One means the retry was
/// dropped; three or more means it recursed, which would turn a persistent
/// failure into a loop instead of a launch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    final tempDir = await Directory.systemTemp.createTemp('builder_retry');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  Future<MatrixSdkDatabase> workingDatabase() async => MatrixSdkDatabase.init(
    'builder_retry_test',
    database: await databaseFactoryFfi.openDatabase(':memory:'),
    sqfliteFactory: databaseFactoryFfi,
  );

  test(
    'retries once and returns the database when the first open fails',
    () async {
      var attempts = 0;

      final database = await flutterMatrixSdkDatabaseBuilder(
        'builder_retry_test',
        constructDatabase: (_) async {
          attempts++;
          if (attempts == 1) throw Exception('first open fails');
          return workingDatabase();
        },
      );

      expect(
        attempts,
        2,
        reason: 'the failed open should be retried exactly once',
      );
      expect(database, isNotNull);
    },
  );

  test('gives up after the retry rather than recursing', () async {
    var attempts = 0;

    await expectLater(
      flutterMatrixSdkDatabaseBuilder(
        'builder_retry_test',
        constructDatabase: (_) async {
          attempts++;
          throw Exception('open fails every time');
        },
      ),
      throwsA(isA<Exception>()),
    );

    expect(
      attempts,
      2,
      reason: 'a persistent failure must stop after one retry',
    );
  });

  test('says when it deleted the database file it could not open', () async {
    final directory = await getLibraryDirectory();
    final file = File(join(directory.path, 'builder_retry_test.sqlite'));
    await file.writeAsString('not a database');
    var deletions = 0;
    var attempts = 0;

    await flutterMatrixSdkDatabaseBuilder(
      'builder_retry_test',
      onDeleted: () => deletions++,
      constructDatabase: (_) async {
        if (++attempts == 1) throw Exception('first open fails');
        return workingDatabase();
      },
    );

    expect(deletions, 1);
    expect(await file.exists(), isFalse);
  });

  test('a failure met again by a later open is reported once', () async {
    ErrorHandler.resetReportedOnceKeysForTest();

    for (var i = 0; i < 2; i++) {
      await expectLater(
        flutterMatrixSdkDatabaseBuilder(
          'builder_retry_test',
          constructDatabase: (_) async => throw Exception('open fails'),
        ),
        throwsA(isA<Exception>()),
      );
    }

    expect(ErrorHandler.reportedOnceKeysForTest, {
      'database_open_failed:builder_retry_test',
      'database_open_retry_failed:builder_retry_test',
    });
  });

  test('does not retry when the first open succeeds', () async {
    var attempts = 0;

    await flutterMatrixSdkDatabaseBuilder(
      'builder_retry_test',
      constructDatabase: (_) async {
        attempts++;
        return workingDatabase();
      },
    );

    expect(attempts, 1);
  });

  // #10085: `MatrixSdkDatabase.init` already opens the store. A second open
  // leaves a connection nothing closes, and on web it blocks the store's
  // deletion.
  test('opens the store once', () async {
    final counter = await StoreOpenCounter.open();
    addTearDown(counter.close);

    await flutterMatrixSdkDatabaseBuilder(
      'builder_retry_test',
      constructDatabase: (_) => MatrixSdkDatabase.init(
        'builder_retry_test',
        database: counter,
        sqfliteFactory: databaseFactoryFfi,
      ),
    );

    expect(counter.opens, 1);
  });
}
