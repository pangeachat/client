// One course's ordered objective (Mission) sequence and its per-objective
// activities, built from a quest outline. The shared data shape the next-Mission
// resolver (quest_progression_resolver.dart) consumes. Pure — no Matrix or
// network. Nothing is locked anymore; progression only ranks (#7186). Design:
// quests.instructions.md.

import 'package:fluffychat/features/quests/activity_family.dart';

/// The XP a learner must earn under a Mission for it to count as complete
/// (#9420) when the course sets no override: the Standard preset. Lowered
/// together with [kGoalXp] (#9601) to stay generally balanced. The instructor
/// picks a preset or a custom value in the admin dashboard (org
/// admin-dash doc, "Teacher surfaces in the client").
const int kDefaultXpToCompleteObjective = 1000;

/// The XP a new course is created asking for on each Can-Do (admin-dash#569).
/// Saved on the course, so [kDefaultXpToCompleteObjective] still holds for
/// every course made before this that never set a number.
const int kNewCourseXpToCompleteObjective = 2000;

/// The XP one star stands for: a learner has one star on a Can-Do for each of
/// these in their best total on it, whatever number a course asks for (#10087).
const int kXpPerStar = 1000;

/// What one fully earned activity goal pays in a session played on Easy. The
/// harder levels pay a multiple of it (`PlayLevel.goalXp`, #10231), and each
/// session saves its own figure when it starts (`Room.goalXp`). Lowered
/// together with [kDefaultXpToCompleteObjective] (#9601) to stay generally
/// balanced.
const int kGoalXp = 50;

/// One course's ordered objective sequence and the activities that satisfy each
/// objective, plus the XP threshold that completes an objective. Built from a
/// quest outline (the ordered sequence and its per-objective activities).
class CourseLoOutline {
  /// The key a per-course surface scopes its rollup by — the course ROOM id
  /// for joined courses, or the quest uuid for scoped/preview outlines that
  /// have no room. Identity, not decoration: Missions are a shared catalog
  /// reused across quests, so a resolution spanning several joined courses can
  /// hold the same Mission more than once — this is how a per-course surface
  /// finds ITS rollup instead of a cross-course blend. The room id (never the
  /// quest uuid) is what keeps two courses built from ONE quest distinct
  /// (#8087).
  final String courseId;

  /// The quest (course-plan) uuid this outline resolved from, when known. The
  /// second key: two courses of one quest carry distinct [courseId]s but the
  /// same [questId], which is how the world-map band counts the quest once
  /// instead of double-counting per room. Null for legacy callers that only
  /// have one id — dedupe then falls back to [courseId].
  final String? questId;

  final List<String> orderedLoIds;
  final Map<String, Set<String>> activityIdsByLo;

  /// Each Mission's word list — every suggested word across its activities,
  /// lowercased. Practice on one of these words outside a session counts
  /// toward the Mission (#9420). Empty for a caller with no plans.
  final Map<String, Set<String>> lemmasByLo;

  /// The XP that completes a Mission in this course — the instructor's
  /// setting, or [kDefaultXpToCompleteObjective].
  final int xpToComplete;

  /// What the course credits beyond the shown activities: its hidden and
  /// removed activities, and each activity's copies. [CourseCredit.none] for
  /// a course without a copy, where only [activityIdsByLo] counts.
  final CourseCredit credit;

  /// When each Mission is due, for those the teacher dated in this course.
  final Map<String, DateTime> dueAtByLo;

  const CourseLoOutline({
    required this.courseId,
    this.questId,
    required this.orderedLoIds,
    required this.activityIdsByLo,
    this.lemmasByLo = const {},
    this.xpToComplete = kDefaultXpToCompleteObjective,
    this.credit = CourseCredit.none,
    this.dueAtByLo = const {},
  });

  /// The Missions this course counts a session of [activityId] toward: those
  /// that show it, or with a course Can-Do list any member of its family,
  /// hidden activities included (activity_family.dart).
  Set<String> missionsCrediting(String activityId) {
    if (!credit.isEmpty && !credit.family.containsKey(activityId)) return {};
    final canonical = credit.canonicalOf(activityId);
    return {
      for (final MapEntry(key: missionId, value: shown)
          in activityIdsByLo.entries)
        if (shown
            .followedBy(credit.removedByLo[missionId] ?? const [])
            .any((id) => credit.canonicalOf(id) == canonical))
          missionId,
    };
  }

  /// The position in [dueDates] (each Mission's due date, in course order) of
  /// the first still due at [now]: the Mission the class is on. Null when no
  /// date is still ahead.
  static int? firstStillDue(List<DateTime?> dueDates, DateTime now) {
    final index = dueDates.indexWhere((dueAt) => dueAt?.isAfter(now) ?? false);
    return index < 0 ? null : index;
  }

  /// The position in [dueDates] (each shown Mission's due date, in course
  /// order) of the Mission a course opens on without the learner's progress:
  /// the one the class is on, else the first. The course page and the course
  /// map both read it, so the map shows the Mission the circles do
  /// (world-map.instructions.md).
  static int openingIndexWithoutProgress(
    List<DateTime?> dueDates,
    DateTime now,
  ) => firstStillDue(dueDates, now) ?? 0;
}
