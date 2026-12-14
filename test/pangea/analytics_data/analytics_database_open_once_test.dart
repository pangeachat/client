import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import '../../utils/store_open_counter.dart';

/// #10085: the store was opened twice, once by [AnalyticsDatabase.init] and
/// again by the builder. On web the first connection was never closed, and
/// it blocked the store's deletion at sign-out forever, so a sign-out the
/// server caused never reached the welcome page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(sqfliteFfiInit);

  test('opening an open store keeps its one connection', () async {
    final counter = await StoreOpenCounter.open();
    addTearDown(counter.close);

    final db = await AnalyticsDatabase.init(
      'analytics_open_once_test',
      database: counter,
      sqfliteFactory: databaseFactoryFfi,
    );
    await db.open();

    expect(counter.opens, 1);
  });
}
