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

  /// Set when a read of the events newer than the store failed: the time
  /// that read asked from. Events that arrive by sync afterwards move the
  /// store's newest time past the ones the read missed, so the next read
  /// asks from here instead (#10394).
  final DateTime? newerOwedSince;

  const AnalyticsHistoryLoad({
    required this.complete,
    required this.predatesRecord,
    this.resumeFrom,
    this.newerOwedSince,
  });

  const AnalyticsHistoryLoad.finished()
    : complete = true,
      resumeFrom = null,
      predatesRecord = false,
      newerOwedSince = null;

  AnalyticsHistoryLoad continuingFrom(String? olderFrom) =>
      AnalyticsHistoryLoad(
        complete: false,
        resumeFrom: olderFrom,
        predatesRecord: predatesRecord,
        newerOwedSince: newerOwedSince,
      );

  AnalyticsHistoryLoad owingNewerSince(DateTime? since) => AnalyticsHistoryLoad(
    complete: complete,
    resumeFrom: resumeFrom,
    predatesRecord: predatesRecord,
    newerOwedSince: since,
  );

  factory AnalyticsHistoryLoad.fromJsonString(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return AnalyticsHistoryLoad(
      complete: json['complete'] as bool,
      resumeFrom: json['resume_from'] as String?,
      predatesRecord: json['predates_record'] as bool,
      newerOwedSince: DateTime.tryParse(
        json['newer_owed_since'] as String? ?? '',
      ),
    );
  }

  String toJsonString() => jsonEncode({
    'complete': complete,
    'resume_from': resumeFrom,
    'predates_record': predatesRecord,
    if (newerOwedSince != null)
      'newer_owed_since': newerOwedSince!.toUtc().toIso8601String(),
  });
}
