import 'dart:convert';

/// An upload of one language's uses that began and that the server has not
/// been seen to accept in full. It may have accepted more than the device
/// knows, if the app closed or a response was lost (#9964).
class UnfinishedUpload {
  final DateTime startedAt;

  /// The events whose uses are already cleared from the device. Two uses of a
  /// message can be identical, so matching what is left against these events
  /// would take a use that was never sent for one that was.
  final Set<String> settledEventIds;

  const UnfinishedUpload(this.startedAt, [this.settledEventIds = const {}]);

  UnfinishedUpload settling(Iterable<String> eventIds) =>
      UnfinishedUpload(startedAt, {...settledEventIds, ...eventIds});

  factory UnfinishedUpload.fromJsonString(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return UnfinishedUpload(
      DateTime.parse(json['started_at'] as String),
      Set<String>.from(json['settled_event_ids'] as List),
    );
  }

  String toJsonString() => jsonEncode({
    'started_at': startedAt.toIso8601String(),
    'settled_event_ids': settledEventIds.toList(),
  });
}
