import 'package:fluffychat/features/analytics/constructs_event.dart';

/// One request's worth of the construct events a learner sent to an analytics
/// room, newest first.
class AnalyticsHistoryPage {
  final List<ConstructAnalyticsEvent> events;

  /// Where the next older page starts. Null once the room's start is reached.
  final String? olderFrom;

  const AnalyticsHistoryPage({required this.events, required this.olderFrom});

  bool get reachedRoomStart => olderFrom == null;
}
