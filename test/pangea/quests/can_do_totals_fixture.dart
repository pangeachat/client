import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/session_xp.dart';

/// The learner's totals over [outlines] when they played each activity of
/// [xpByActivity] once, in a session that saved no Can-Do, for that much chat
/// XP.
CanDoTotals totalsFor(
  Iterable<CourseLoOutline> outlines, {
  Map<String, int> xpByActivity = const {},
  Map<String, int> practiceXpByLemma = const {},
}) => CanDoTotals.of(
  courses: outlines,
  sessions: [
    for (final activityId in xpByActivity.keys)
      SessionXp(
        activityId: activityId,
        roomId: activityId,
        goalXp: 0,
        goalsAt: null,
      ),
  ],
  chatXpByRoom: xpByActivity,
  practiceXpByLemma: practiceXpByLemma,
);

/// [resolveProgression] over [totalsFor] the same courses.
ProgressionResolution resolveFor({
  required Iterable<CourseLoOutline> outlines,
  Map<String, int> xpByActivity = const {},
  Map<String, int> practiceXpByLemma = const {},
  DateTime? now,
}) => resolveProgression(
  outlines: outlines,
  totals: totalsFor(
    outlines,
    xpByActivity: xpByActivity,
    practiceXpByLemma: practiceXpByLemma,
  ),
  now: now,
);
