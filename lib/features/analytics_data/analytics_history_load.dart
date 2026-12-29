import 'dart:convert';

/// How much of a language's analytics room the device has read into its
/// store. Later reads ask only for what is newer than the store, so a store
/// that is not [complete] would otherwise keep its gap for good (#10367).
class AnalyticsHistoryLoad {
  /// Whether the store holds every event back to the room's start.
  final bool complete;

  /// Where the read continues toward the room's start. Null reads from the
  /// newest event.
  final String? resumeFrom;

  /// Whether the store was filled before this record was kept. Such a store
  /// may lack its older events or its per-word totals (#10364), and stays in
  /// use while it is checked.
  final bool predatesRecord;

  const AnalyticsHistoryLoad({
    required this.complete,
    required this.predatesRecord,
    this.resumeFrom,
  });

  const AnalyticsHistoryLoad.finished()
    : complete = true,
      resumeFrom = null,
      predatesRecord = false;

  AnalyticsHistoryLoad continuingFrom(String? olderFrom) =>
      AnalyticsHistoryLoad(
        complete: false,
        resumeFrom: olderFrom,
        predatesRecord: predatesRecord,
      );

  factory AnalyticsHistoryLoad.fromJsonString(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return AnalyticsHistoryLoad(
      complete: json['complete'] as bool,
      resumeFrom: json['resume_from'] as String?,
      predatesRecord: json['predates_record'] as bool,
    );
  }

  String toJsonString() => jsonEncode({
    'complete': complete,
    'resume_from': resumeFrom,
    'predates_record': predatesRecord,
  });
}
