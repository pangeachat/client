import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

/// An error that carries its own report.
///
/// The handler that catches an error often knows nothing about it: a loading
/// dialog or a background catch has no response, room or quest to pass. Such
/// an error carries that data itself, in [reportData], and
/// `ErrorHandler.logError` adds it to every report of the error.
///
/// `ErrorHandler.logError` also reports each one only once. Two handlers can
/// receive the same failure, for example when a dialog and a background task
/// wait on the same save. The client error contract still wants one event
/// (repos-and-error-handling.instructions.md).
abstract interface class SelfDescribingError implements Exception {
  /// Data for the report. Values that change from one event to the next go
  /// here, not in `toString()`, which is the report's title.
  Map<String, dynamic> get reportData;

  /// The level to report it at, or null for the severity table's
  /// (`PangeaHttpException.severityOf`). A caller's explicit level still wins.
  SentryLevel? get reportLevel;
}
