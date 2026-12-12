import 'package:collection/collection.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_output.dart';

/// The message that earned [goals], where a goal's XP bursts (#9929).
///
/// The award's cited evidence comes first. Without one, the newest
/// orchestrator output counts only when it names one of [goals] for
/// [awardKey], and then it is the message that output was judged on. Null
/// when neither names a message, as when a goal is awarded at the summary or
/// during a call. The caller still checks that the message is the learner's
/// own and in view, so a burst never lands on someone else's message or an
/// old one.
String? goalEarningEventId({
  required Iterable<ActivityRoleGoal> goals,
  required String awardKey,
  required OrchestratorAwardedGoals awarded,
  required OrchestratorOutput? latestOutput,
}) {
  final cited = goals
      .map((g) => awarded.citedEventId(awardKey, g.id, goalSlug: g.goalSlug))
      .nonNulls
      .firstOrNull;
  if (cited != null) return cited;

  final judged = latestOutput?.goalCompletion
      .where((c) => c.roleId == awardKey)
      .expand((c) => c.goalIds)
      .toSet();
  if (judged == null || judged.isEmpty) return null;
  final named = goals.any(
    (g) => judged.contains(g.id) || judged.contains(g.goalSlug),
  );
  return named ? latestOutput!.basedOnEventId : null;
}
