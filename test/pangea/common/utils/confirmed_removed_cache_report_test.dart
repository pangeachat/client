import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/confirmed_removed_cache.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

ConfirmedRemovedCache _cache(String boxName) => ConfirmedRemovedCache(
  boxName: boxName,
  storageKey: 'confirmed_removed',
  retention: const Duration(days: 7),
  now: DateTime.now,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(ErrorHandler.resetReportedOnceKeysForTest);
  tearDown(() {
    ErrorHandler.resetReportedOnceKeysForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
  });

  test(
    'a load that cannot open its box is reported once for the box',
    () async {
      // No path_provider handler: opening the box throws.
      final cache = _cache('confirmed_removed_report_unopenable');
      await cache.load;

      expect(
        ErrorHandler.reportedOnceKeysForTest,
        contains(
          'confirmed-removed-cache-load:confirmed_removed_report_unopenable',
        ),
      );
    },
  );

  test('a load that opens its box reports nothing', () async {
    final dir = Directory.systemTemp.createTempSync('confirmed_removed_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => dir.path);

    final cache = _cache('confirmed_removed_report_ok');
    await cache.load;

    expect(ErrorHandler.reportedOnceKeysForTest, isEmpty);
  });
}
