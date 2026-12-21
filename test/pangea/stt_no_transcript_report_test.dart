import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/no_transcript_exception.dart';
import 'sentry_capture_harness.dart';

/// CLIENT-EVR: a voice message in which speech-to-text found no words is the
/// choreographer's answer about what the learner recorded, not a failure in
/// code, so it is reported at info.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SentryCaptureHarness sentry;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
  });

  tearDown(() => sentry.close());

  test('is reported at info', () async {
    final event = await sentry.capture(
      () => ErrorHandler.logError(e: NoTranscriptException(), data: {}),
    );

    expect(event.level, SentryLevel.info);
    expect(
      '${event.throwable}',
      'SpeechToText: no transcript available for audio',
    );
  });

  test('each voice message with no words is its own report', () async {
    await sentry.capture(
      () => ErrorHandler.logError(e: NoTranscriptException(), data: {}),
    );
    final second = await sentry.capture(
      () => ErrorHandler.logError(e: NoTranscriptException(), data: {}),
    );

    expect(second.level, SentryLevel.info);
  });

  test('is still an Exception for the callers that catch one', () {
    expect(NoTranscriptException(), isA<Exception>());
  });
}
