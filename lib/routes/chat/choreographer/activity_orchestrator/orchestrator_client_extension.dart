import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';

extension OrchestratorClientExtension on Client {
  /// The goals of role [roleId] the learner has been awarded in any of their
  /// sessions of [activityId]. Each room's awards are read under the
  /// learner's own award key there ([ActivityRolesRoomExtension.ownAwardKey]):
  /// the role id in a roleplay, their seat in a discussion, where every
  /// student holds the same role.
  Set<String> scanCompletedGoalIds({
    required String? activityId,
    required ActivityPlanModel? activity,
    required String roleId,
  }) {
    if (activityId == null) return {};
    final role = activity?.roles[roleId];
    if (role == null) return {};
    final completed = <String>{};
    for (final room in rooms) {
      if (room.activityId != activityId) continue;
      if (room.ownRoleState?.id != roleId) continue;
      final awardKey = room.ownAwardKey;
      if (awardKey == null) continue;
      final awarded = room.orchestratorAwardedGoals;
      for (final g in role.allGoals) {
        if (awarded.isGoalCompletedForRole(
          awardKey,
          g.id,
          goalSlug: g.goalSlug,
        )) {
          completed.add(g.id);
        }
      }
    }
    return completed;
  }

  /// Profile star total: counts saved sessions only. Stars earned in a
  /// session bank into this total when the session is auto-saved on
  /// completion — see activity-session.instructions.md → "Completion saves
  /// itself".
  /// The name predates client#9420, which made goals diamonds: this is the
  /// profile's banked goal counter. In-session diamonds stay live, and so do
  /// a Mission's and an activity's XP; this total waits for the save.
  int totalStarsEarned(LanguageModel lang) {
    final sessions = <SessionStars>[];
    for (final room in rooms) {
      final activityId = room.activityId;
      final activityLang = room.activityPlan?.req.targetLanguage;
      final roleId = room.ownRoleState?.id;
      if (activityId == null || roleId == null || activityLang == null) {
        continue;
      }

      if (lang.langCodeShort != activityLang.split('-').first) continue;

      sessions.add((
        activityId: activityId,
        // Counted through the plan's own goals, like every other reader of this
        // state (and like `userStarsByActivity`, which the course panel sums):
        // the raw award list can hold an id the current plan no longer carries,
        // and records one goal under BOTH its slug and its id during the
        // migration window, either of which would count a star twice. This
        // total is published and never lowered, so an over-count is permanent.
        earned: room.ownCompletedGoals.length,
        saved: room.hasArchivedActivity,
      ));
    }
    return totalBankedStars(sessions);
  }
}

typedef SessionStars = ({String activityId, int earned, bool saved});

/// Sums banked stars: saved sessions only, deduped to the best run per
/// activity so replays don't double-count.
@visibleForTesting
int totalBankedStars(Iterable<SessionStars> sessions) {
  final byActivity = <String, int>{};
  for (final session in sessions) {
    if (!session.saved) continue;
    if (session.earned > (byActivity[session.activityId] ?? 0)) {
      byActivity[session.activityId] = session.earned;
    }
  }
  return byActivity.values.fold<int>(0, (a, b) => a + b);
}
