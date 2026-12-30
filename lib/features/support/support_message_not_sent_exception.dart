import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// A message to support that never reached the server, where the SDK answered
/// null instead of throwing.
class SupportMessageNotSentException implements SelfDescribingError {
  /// What stopped it, for the sentence the user reads. It is never reported:
  /// its text can hold the user's words. Null when the SDK kept none.
  final Object? cause;

  /// The cause as `Room.sendFailureData` describes it, without its text.
  @override
  final Map<String, Object?> reportData;

  const SupportMessageNotSentException({
    required this.cause,
    required this.reportData,
  });

  @override
  SentryLevel get reportLevel => PangeaHttpException.severityOf(cause);

  @override
  String toString() => 'The message to support was not sent';
}
