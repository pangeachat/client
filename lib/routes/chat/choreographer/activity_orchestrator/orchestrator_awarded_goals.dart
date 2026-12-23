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

  const OrchestratorAwardedGoals({
    this.awards = const {},
    this.legacyFlatGoalIds = const [],
    this.citedEventIds = const {},
  });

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
    );
  }

  Map<String, dynamic> toJson() => {
    "awards": awards,
    "legacy_flat_goal_ids": legacyFlatGoalIds,
  };
}
