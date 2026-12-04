import 'package:fluffychat/features/room_summaries/activity_sessions_status_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';

class RoomSummariesModel {
  final Map<String, RoomSummaryResponse> _roomSummaries;
  RoomSummariesModel(this._roomSummaries);

  RoomSummaryResponse? getRoomSummary(String roomId) => _roomSummaries[roomId];
}

class ActivitySessionSummariesModel extends RoomSummariesModel {
  final String activityId;
  ActivitySessionSummariesModel(
    super._roomSummaries, {
    required this.activityId,
  });

  Map<String, RoomSummaryResponse> get _activityInstances =>
      Map<String, RoomSummaryResponse>.fromEntries(
        _roomSummaries.entries.where(
          (e) => e.value.isActivityInstance(activityId),
        ),
      );

  Set<String> get openSessions => _activityInstances.entries
      .where((e) => e.value.isActivityOpenToJoin)
      .map((e) => e.key)
      .toSet();

  ActivitySessionsStatusModel get activitySessionStatuses =>
      ActivitySessionsStatusModel(_activityInstances);

  /// The sessions this model shows as live (unfinished, with someone seated
  /// still in the room) that [live], a read of live sessions only, no longer
  /// carries, leaving out [keep]. Such a session has ended, emptied or left
  /// the course since this model was read: a live-only read leaves it out
  /// rather than answering it in its new state, so laying [live] over this
  /// model would keep offering it.
  Set<String> liveSessionsMissingFrom(
    Map<String, RoomSummaryResponse> live, {
    bool Function(String roomId)? keep,
  }) => {
    for (final MapEntry(key: id, value: summary) in _activityInstances.entries)
      if (!summary.isFinished &&
          summary.hasPresentNonBotMember &&
          !live.containsKey(id) &&
          !(keep?.call(id) ?? false))
        id,
  };

  /// This model with [previews] laid over it: a fresher read replaces the
  /// sessions it covers, and every session it leaves out keeps its last read.
  ActivitySessionSummariesModel withPreviews(
    Map<String, RoomSummaryResponse> previews,
  ) => ActivitySessionSummariesModel({
    ..._roomSummaries,
    ...previews,
  }, activityId: activityId);
}
