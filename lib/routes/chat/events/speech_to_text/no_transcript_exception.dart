import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// Speech-to-text found no words in a voice message: the choreographer's
/// answer to a recording of silence or noise.
///
/// The transcript view shows its "transcription failed" state for it. It is
/// reported at info, not error: the answer is about what the learner
/// recorded, and nothing in code can change it (repos-and-error-handling,
/// Severity policy; CLIENT-EVR).
class NoTranscriptException implements SelfDescribingError {
  // Not const: each failure is its own report, and logError reports one
  // instance only once.
  NoTranscriptException();

  @override
  SentryLevel? get reportLevel => SentryLevel.info;

  @override
  Map<String, dynamic> get reportData => const {};

  @override
  String toString() => 'SpeechToText: no transcript available for audio';
}
