/// How far a role is toward one goal it has not earned: its diamond is
/// [done] of [total] full, with a [hint] on what is still missing (empty
/// when there is none). The bot writes it from the orchestrator's answer
/// (#10084, pangeachat/2-step-choreographer#3430).
class GoalProgress {
  final int done;
  final int total;
  final String hint;

  const GoalProgress({required this.done, required this.total, this.hint = ''});

  /// Only an award fills a diamond: whatever was stored, an unearned goal
  /// never reads as full.
  static const double mostUnearned = 0.9;

  double get fraction =>
      total <= 0 ? 0 : (done / total).clamp(0.0, mostUnearned);

  /// Whether the goal fills at all: a quick goal is earned in one go, so it
  /// has neither a fill nor a hint.
  bool get hasBar => total > 1;
}

/// Per-role cumulative goal awards from orchestrator outputs.
///
/// Goals are fulfilled and awarded per role; a goal shared across roles
/// completes independently for each role. `awards` maps role id to that
/// role's awarded goal ids.
///
/// Reads both state shapes: the current per-role
/// `{"awards": {role_id: [goal_ids]}}` and the pre-per-role flat
/// `{"goal_ids": [...]}`. A flat id counts as completed for any role that
/// declares the goal (callers only ask about ids from a role's own goals
/// list), matching the bot's expansion semantics.
class OrchestratorAwardedGoals {
  final Map<String, List<String>> awards;
  final List<String> legacyFlatGoalIds;

  /// Per role, the message each award cites as its evidence, keyed by the
  /// awarded goal id. The bot writes these (`earners`, or
  /// `earners_unresolved` when it could not read the message's sender) only
  /// while its role-attribution flag is on, so an award may cite nothing.
  final Map<String, Map<String, String>> citedEventIds;

  /// Per role, the progress toward each goal not yet earned, keyed by goal
  /// id. Empty until the bot writes `progress`, so a goal with no entry is
  /// simply earned or not.
  final Map<String, Map<String, GoalProgress>> progress;

  const OrchestratorAwardedGoals({
    this.awards = const {},
    this.legacyFlatGoalIds = const [],
    this.citedEventIds = const {},
    this.progress = const {},
  });

  /// [roleId]'s progress toward the goal, slug first as in
  /// [isGoalCompletedForRole]; null when none is recorded.
  GoalProgress? progressForRole(
    String roleId,
    String goalId, {
    String? goalSlug,
  }) {
    final byGoal = progress[roleId];
    if (byGoal == null) return null;
    return (goalSlug == null ? null : byGoal[goalSlug]) ?? byGoal[goalId];
  }

  /// How much of the goal's diamond is gold for [roleId] while it is
  /// unearned, 0 to 1 (#10084); nothing for a quick goal, which has no
  /// progress to show.
  double fillForRole(String roleId, String goalId, {String? goalSlug}) {
    final progress = progressForRole(roleId, goalId, goalSlug: goalSlug);
    return progress == null || !progress.hasBar ? 0.0 : progress.fraction;
  }

  /// Reads `{role_id: {goal_id: {"done": n, "total": n, "hint": s}}}`, skipping any
  /// entry that is not two whole numbers.
  static Map<String, Map<String, GoalProgress>> _progress(
    Map<String, dynamic> json,
  ) {
    final progress = <String, Map<String, GoalProgress>>{};
    final byRole = json["progress"];
    if (byRole is! Map) return progress;
    byRole.forEach((roleId, byGoal) {
      if (roleId is! String || byGoal is! Map) return;
      byGoal.forEach((goalId, entry) {
        final done = entry is Map ? entry["done"] : null;
        final total = entry is Map ? entry["total"] : null;
        final hint = entry is Map ? entry["hint"] : null;
        if (goalId is String && done is int && total is int) {
          (progress[roleId] ??= {})[goalId] = GoalProgress(
            done: done,
            total: total,
            hint: hint is String ? hint.trim() : '',
          );
        }
      });
    });
    return progress;
  }

  /// The message [roleId]'s award of the goal cites, slug first as in
  /// [isGoalCompletedForRole]; null when it cites none.
  String? citedEventId(String roleId, String goalId, {String? goalSlug}) {
    final cited = citedEventIds[roleId];
    if (cited == null) return null;
    return (goalSlug == null ? null : cited[goalSlug]) ?? cited[goalId];
  }

  /// Reads `{role_id: {goal_id: {"event_id": ...}}}`, resolved earners
  /// winning over unresolved ones.
  static Map<String, Map<String, String>> _citedEventIds(
    Map<String, dynamic> json,
  ) {
    final cited = <String, Map<String, String>>{};
    for (final key in ["earners_unresolved", "earners"]) {
      final byRole = json[key];
      if (byRole is! Map) continue;
      byRole.forEach((roleId, byGoal) {
        if (roleId is! String || byGoal is! Map) return;
        byGoal.forEach((goalId, earner) {
          final eventId = earner is Map ? earner["event_id"] : null;
          if (goalId is String && eventId is String) {
            (cited[roleId] ??= {})[goalId] = eventId;
          }
        });
      });
    }
    return cited;
  }

  /// The id [roleId]'s award of the goal names, or null when it was not
  /// awarded. [goalSlug] first — the bot now awards on the content-derived
  /// slug, which survives owner edits — then the Payload [goalId], so awards
  /// written before the slug cutover still render during the migration window.
  String? awardedIdForRole(String roleId, String goalId, {String? goalSlug}) {
    final roleAwards = awards[roleId];
    for (final id in [?goalSlug, goalId]) {
      if ((roleAwards?.contains(id) ?? false) ||
          legacyFlatGoalIds.contains(id)) {
        return id;
      }
    }
    return null;
  }

  /// Whether [roleId] has completed the goal ([awardedIdForRole]).
  bool isGoalCompletedForRole(
    String roleId,
    String goalId, {
    String? goalSlug,
  }) => awardedIdForRole(roleId, goalId, goalSlug: goalSlug) != null;

  static OrchestratorAwardedGoals fromJson(Map<String, dynamic> json) {
    if (json["awards"] == null && json["goal_ids"] != null) {
      return OrchestratorAwardedGoals(
        legacyFlatGoalIds: List<String>.from(json["goal_ids"]),
      );
    }
    return OrchestratorAwardedGoals(
      awards: Map<String, dynamic>.from(
        json["awards"] ?? {},
      ).map((roleId, goalIds) => MapEntry(roleId, List<String>.from(goalIds))),
      legacyFlatGoalIds: List<String>.from(json["legacy_flat_goal_ids"] ?? []),
      citedEventIds: _citedEventIds(json),
      progress: _progress(json),
    );
  }

  Map<String, dynamic> toJson() => {
    "awards": awards,
    "legacy_flat_goal_ids": legacyFlatGoalIds,
  };
}
