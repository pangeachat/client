import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../sentry_capture_harness.dart';

/// A failed fill of a call's peer transcripts reaches Sentry as a fixed type
/// with the cause's type only: the call key and a caught error's text can both
/// carry the call's room id, a credential for the call. The level is still
/// the cause's own.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final harness = SentryCaptureHarness();
  const callKey = r'!secretRoom:example.org|$callEvent';

  setUp(() async {
    ErrorHandler.resetReportedOnceKeysForTest();
    await harness.init();
  });

  tearDown(() => harness.close());

  Future<SentryEvent> reportOf(Object cause) => harness.capture(
    () => CallTranscriptFillFailed.report(
      cause,
      StackTrace.current,
      callKey: callKey,
    ),
  );

  test(
    'reports a fixed type with no room id, call key or cause text',
    () async {
      final event = await reportOf(
        StateError('read failed for https://x/rooms/!secretRoom:example.org'),
      );
      expect(event.throwable, isA<CallTranscriptFillFailed>());
      expect(event.level, SentryLevel.error);
      final sent = [
        event.throwable.toString(),
        ...?event.breadcrumbs?.map((b) => b.data.toString()),
      ].join('\n');
      expect(sent, isNot(contains('secretRoom')));
      expect(sent, isNot(contains('callEvent')));
      expect(sent, contains('StateError'));
    },
  );

  test('a timeout keeps its warning level', () async {
    final event = await reportOf(TimeoutException('slow'));
    expect(event.level, SentryLevel.warning);
  });

  test(
    'a request that never reached a server keeps its warning level',
    () async {
      final event = await reportOf(ClientException('offline'));
      expect(event.level, SentryLevel.warning);
    },
  );

  test('one report per call and cause type', () async {
    expect(
      await CallTranscriptFillFailed.report(
        StateError('a'),
        StackTrace.current,
        callKey: callKey,
      ),
      isTrue,
    );
    expect(
      await CallTranscriptFillFailed.report(
        StateError('b'),
        StackTrace.current,
        callKey: callKey,
      ),
      isFalse,
    );
  });

  test('two calls failing in one outage give one report', () async {
    await reportOf(ClientException('offline'));
    await harness.expectNoReport(
      () => CallTranscriptFillFailed.report(
        ClientException('offline'),
        StackTrace.current,
        callKey: r'!otherRoom:example.org|$otherCall',
      ),
    );
  });

  test('an outage already reported elsewhere this session is not reported '
      'again here', () async {
    await harness.capture(
      () => ErrorHandler.logError(e: ClientException('offline'), data: {}),
    );
    await harness.expectNoReport(
      () => CallTranscriptFillFailed.report(
        ClientException('offline'),
        StackTrace.current,
        callKey: callKey,
      ),
    );
  });
}
