import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'sentry_capture_harness.dart';

/// Covers #10125: an error reported while Sentry is still starting was
/// dropped, because Sentry ignores a report made before it is ready.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final harness = SentryCaptureHarness();

  setUp(() {
    ErrorHandler.resetReportedOnceKeysForTest();
    harness.events.clear();
  });

  tearDown(() => harness.close());

  test('errors reported while Sentry starts are sent once it has', () async {
    final scriptLoaded = Completer<void>();
    final started = ErrorHandler.startSentry(() async {
      await scriptLoaded.future;
      await harness.init();
    });

    final first = Exception('first');
    final noResponse = ClientException('Failed to fetch');
    final stack = StackTrace.current;
    final reports = [
      ErrorHandler.logError(e: first, s: stack, data: {'id': 1}),
      ErrorHandler.logError(e: noResponse, data: {}),
    ];
    await pumpEventQueue();
    expect(harness.events, isEmpty);

    scriptLoaded.complete();
    await started;
    await Future.wait(reports);
    await pumpEventQueue();

    expect(harness.events.map((e) => e.throwable), [first, noResponse]);
    expect(harness.events.first.breadcrumbs?.last.data, {'id': 1});
    expect(harness.events.last.level, SentryLevel.warning);
  });

  test('a failed start does not hold reports for good', () async {
    await harness.init();
    final failure = StateError('no Sentry');
    late Future<void> report;
    await expectLater(
      ErrorHandler.startSentry(() async {
        report = ErrorHandler.logError(e: Exception('held'), data: {});
        throw failure;
      }),
      throwsA(failure),
    );
    await report;
    await pumpEventQueue();
    expect(harness.events, hasLength(1));

    final later = await harness.capture(
      () => ErrorHandler.logError(e: Exception('later'), data: {}),
    );
    expect(later.throwable.toString(), contains('later'));
  });
}
