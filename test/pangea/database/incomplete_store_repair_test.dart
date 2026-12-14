import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/pangea/common/utils/incomplete_store_repair.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import '../sentry_capture_harness.dart';

/// #10070: a web tab started from a local store that had a sync position but
/// had lost the account's settings and courses, so the server never sent them
/// again. The store comes from another tab clearing it on a refused token
/// renewal while this tab kept saving its sync position and sign-in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const clientName = 'incomplete_store_test';
  late String path;
  late SentryCaptureHarness sentry;

  setUpAll(() async {
    sqfliteFfiInit();
    final tempDir = await Directory.systemTemp.createTemp('incomplete_store');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  setUp(() async {
    path =
        '${(await Directory.systemTemp.createTemp('incomplete_store')).path}/store.sqlite';
    sentry = SentryCaptureHarness();
    await sentry.init();
  });

  tearDown(() => sentry.close());

  /// One tab's handle on the shared store. Each handle keeps its own
  /// in-memory caches, as each browser tab does over the one IndexedDB.
  Future<MatrixSdkDatabase> openTab() async => MatrixSdkDatabase.init(
    clientName,
    database: await databaseFactoryFfi.openDatabase(path),
    sqfliteFactory: databaseFactoryFfi,
  );

  Future<void> signIn(MatrixSdkDatabase db, {String? prevBatch}) =>
      db.insertClient(
        clientName,
        'https://hs.invalid',
        'token-1',
        null,
        'refresh-1',
        '@teacher:hs.invalid',
        'DEVICE',
        null,
        prevBatch,
        null,
      );

  /// What a full sync leaves: push rules, the app's settings, a course.
  Future<void> fullSync(MatrixSdkDatabase db) async {
    await db.storeAccountData('m.push_rules', {'global': {}});
    await db.storeAccountData('profile', {
      'user_settings': {'target_language': 'es'},
    });
    await db.storePrevBatch('since-1');
  }

  /// Runs [repair] while capturing the one report it makes.
  Future<(bool, SentryEvent)> repairCapturing(
    Future<bool> Function() repair,
  ) async {
    late Future<bool> repaired;
    final event = await sentry.capture(() => repaired = repair());
    return (await repaired, event);
  }

  test(
    'a store another tab cleared and this tab wrote back into is reloaded from the server',
    () async {
      final survivor = await openTab();
      await signIn(survivor);
      await fullSync(survivor);
      await survivor.getClient(clientName); // as Client.init reads it

      // Another tab's renewal is refused, and it signs out and clears the store.
      final loser = await openTab();
      await loser.clear();

      // The surviving tab syncs, then renews its token.
      await survivor.storePrevBatch('since-2');
      await survivor.updateClient(
        'https://hs.invalid',
        'token-2',
        null,
        'refresh-2',
        '@teacher:hs.invalid',
        'DEVICE',
        null,
        'since-2',
        null,
      );

      final newTab = await openTab();
      final before = await newTab.getClient(clientName);
      expect(before!['prev_batch'], 'since-2', reason: 'the broken state');
      expect(await newTab.getAccountData(), isEmpty);

      final (repaired, event) = await repairCapturing(
        () => repairIncompleteStore(newTab, clientName),
      );

      expect(repaired, isTrue);
      expect(event.throwable, isA<IncompleteStoreException>());
      expect(event.level, SentryLevel.warning);
      final after = await (await openTab()).getClient(clientName);
      expect(
        after!['prev_batch'],
        isNull,
        reason: 'the next sync must be a full one',
      );
      expect(after['token'], 'token-2', reason: 'the sign-in stays');
      expect(after['refresh_token'], 'refresh-2');
    },
  );

  test('a complete store is left alone', () async {
    final db = await openTab();
    await signIn(db);
    await fullSync(db);

    await sentry.expectNoReport(() async {
      expect(await repairIncompleteStore(db, clientName), isFalse);
    });
    expect((await db.getClient(clientName))!['prev_batch'], 'since-1');
    expect((await db.getAccountData()).keys, contains('profile'));
  });

  test('a store that has not synced yet is left alone', () async {
    final db = await openTab();
    await signIn(db);

    await sentry.expectNoReport(() async {
      expect(await repairIncompleteStore(db, clientName), isFalse);
    });
  });

  test('a signed-out store is left alone', () async {
    final db = await openTab();

    await sentry.expectNoReport(() async {
      expect(await repairIncompleteStore(db, clientName), isFalse);
    });
  });

  test(
    'the database builder repairs the store before the client starts',
    () async {
      final seeded = await openTab();
      await signIn(seeded, prevBatch: 'since-1');

      final (_, event) = await repairCapturing(() async {
        await flutterMatrixSdkDatabaseBuilder(
          clientName,
          constructDatabase: (_) => openTab(),
        );
        return true;
      });

      expect(event.throwable, isA<IncompleteStoreException>());
      expect(
        (await (await openTab()).getClient(clientName))!['prev_batch'],
        isNull,
      );
    },
  );

  test(
    'a failed repair is reported and the store is kept, never deleted',
    () async {
      final seeded = await openTab();
      await signIn(seeded, prevBatch: 'since-1');
      await fullSync(seeded);

      var attempts = 0;
      late Future<DatabaseApi> built;
      final event = await sentry.capture(
        () => built = flutterMatrixSdkDatabaseBuilder(
          clientName,
          constructDatabase: (_) {
            attempts++;
            return openTab();
          },
          repairStore: (_, _) async => throw StateError('repair failed'),
        ),
      );
      await built;

      expect(event.throwable, isA<StateError>());
      expect(attempts, 1, reason: 'no delete-and-retry');
      final after = await (await openTab()).getClient(clientName);
      expect(after!['prev_batch'], 'since-1');
      expect(after['token'], 'token-1');
    },
  );
}
