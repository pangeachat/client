/// One activity session as Mission XP counts it: the activity it is of, its
/// room, what its goals pay, and when they were last awarded. The room's own
/// XP counts as it is earned; the completion replay dates the goals' XP by
/// [goalsAt] (`MissionCompletionReplay`).
class SessionXp {
  final String activityId;
  final String roomId;
  final int goalXp;

  /// When the session's goals were last awarded: the time of its awards'
  /// state event, which each award rewrites, so a completion an earlier goal
  /// made is replayed late, never early. Null when it has none.
  final DateTime? goalsAt;

  const SessionXp({
    required this.activityId,
    required this.roomId,
    required this.goalXp,
    required this.goalsAt,
  });
}
