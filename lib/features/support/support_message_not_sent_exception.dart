import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/pangea/extensions/send_failure_report_extension.dart';

/// A message to support that did not reach the server.
class SupportMessageNotSentException implements SelfDescribingError {
  /// What stopped it, for the sentence the user reads. Only its kind is
  /// reported: its text can hold the user's words. Null when the SDK kept none.
  final Object? cause;

  const SupportMessageNotSentException(this.cause);

  @override
  Map<String, Object?> get reportData => switch (cause) {
    null => const {'sendError': 'unrecorded'},
    final cause => SendFailureReport.describe(cause),
  };

  @override
  SentryLevel get reportLevel => PangeaHttpException.severityOf(cause);

  @override
  String toString() => 'The message to support was not sent';
}
