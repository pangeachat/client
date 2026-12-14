import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics_data/analytics_database.dart';

/// The real database, counting how many times a store is opened on it: each
/// `BoxCollection.open` sets its tables up in one batch.
class _CountingDatabase implements Database {
  _CountingDatabase(this._inner);

  final Database _inner;
  int batches = 0;

  @override
  Batch batch() {
    batches++;
    return _inner.batch();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// #10085: the store was opened twice, once by [AnalyticsDatabase.init] and
/// again by the builder. On web the first connection was never closed, and
/// it blocked the store's deletion at sign-out forever, so a sign-out the
/// server caused never reached the welcome page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(sqfliteFfiInit);

  test('opening an open store keeps its one connection', () async {
    final sqlite = await databaseFactoryFfi.openDatabase(
      ':memory:',
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(sqlite.close);
    final counting = _CountingDatabase(sqlite);

    final db = await AnalyticsDatabase.init(
      'analytics_open_once_test',
      database: counting,
      sqfliteFactory: databaseFactoryFfi,
    );
    await db.open();

    expect(counting.batches, 1);
  });
}
