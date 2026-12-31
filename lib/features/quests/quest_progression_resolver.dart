// The shared client-side next-Mission resolver. Nothing is locked, so the
// question is not "is this allowed?" but "where should the learner go next?" —
// resolved ONCE from data the client already holds and shared by every surface
// that preferences by progression (the world map's Priority matrix, the
// activity start page). Pure logic — no Matrix or network — so it stays
// unit-testable. Design: quests.instructions.md, world-map.instructions.md.

import 'dart:math';

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';

/// How far along a quest the next-Mission gradient reaches before decaying to
/// zero. The anchor Mission scores 1.0; each Mission further along loses
/// 1/[kBandFalloffMissions], hitting 0 this many Missions past the anchor. A
/// hand-set lever, tuned by observation (world-map.instructions.md: "weights are
/// levers, learned later").
const int kBandFalloffMissions = 3;

/// The relevance-band ceiling: the next-Mission gradient is summed across the
/// learner's in-scope quests and saturates here, keeping it under the heavier
/// `joinable` score term (world-map.instructions.md Priority matrix).
const double kBandCeiling = 2.0;

/// One Mission's XP rollup in one course: the learner's one total on it, by
/// source, against the number the course asks for (#9420). The total is the
/// same in every course that carries the Mission (#10087).
class MissionProgress {
  final MissionXpBreakdown breakdown;

  /// The best XP on the learner's own record of the Mission.
  final int recordedBest;

  /// The stars on the learner's own record of the Mission. It can hold one
  /// their XP alone would not give, from before stars were counted by XP
  /// ([CanDoStars.current]).
  final int recordedStars;

  /// What the Mission's meter counts against: the number the course asks for
  /// now.
  final int threshold;

  /// Read from the record saved for a course in another language than the
  /// learner's current one. Only [breakdown] is in that language: the finer
  /// splits the app keeps are the current language's, so they are not shown
  /// beside it.
  final bool saved;

  const MissionProgress({
    required this.breakdown,
    required this.threshold,
    this.recordedBest = 0,
    this.recordedStars = 0,
    this.saved = false,
  });

  /// The most XP the learner has ever had on the Mission, which completes it.
  int get bestXp => max(recordedBest, xp);

  int get xp => breakdown.total;

  /// A Mission is complete once the learner's best XP on it reaches the number
  /// the course asks for now, so a teacher's new number decides it again
  /// (#10086). See quests.instructions.md.
  bool get satisfied => bestXp >= threshold;

  /// How many stars the course asks for on the Mission: [threshold] in stars.
  /// Teachers set it in whole stars; in an older course that asks for part of
  /// a star, the part counts as one.
  int get starsAsked => max(1, (threshold / kXpPerStar).ceil());

  /// The learner's own stars on the Mission: one per [kXpPerStar] of their
  /// best, or more where their record holds more, whatever the course asks.
  /// They are not capped at [starsAsked], as [xp] is not at [threshold]: 2,655
  /// XP where the course asks for 1,000 is 2 stars of 1.
  int get starsEarned => max(recordedStars, bestXp ~/ kXpPerStar);

  /// How full the Mission's meter is: full once complete, whatever the XP is
  /// now. Surplus XP shows raw in the count (e.g. 340/300).
  double get fraction => satisfied ? 1 : (xp / threshold).clamp(0.0, 1.0);
}

/// Where a Mission's (or an activity's) XP came from: chat messages, voice
/// messages and calls (speaking), goal checkmarks, and practice. The four sum
/// to the XP the resolver counts.
class MissionXpBreakdown {
  final int chat;
  final int speaking;
  final int goals;
  final int practice;

  const MissionXpBreakdown({
    this.chat = 0,
    this.speaking = 0,
    this.goals = 0,
    this.practice = 0,
  });

  static const zero = MissionXpBreakdown();

  int get total => chat + speaking + goals + practice;

  /// Everything earned by talking in an activity: typed messages, voice
  /// messages and calls, and goals — the "Conversation" share every Mission
  /// meter shows beside [practice] (#9559).
  int get conversation => chat + speaking + goals;

  /// The practice XP earned outside any session on [lemmas] — a Mission's
  /// word list — read from [practiceXpByLemma]. A word on two Missions' lists
  /// counts for both.
  static int practiceFor(
    Iterable<String> lemmas,
    Map<String, int> practiceXpByLemma,
  ) {
    var xp = 0;
    for (final lemma in lemmas) {
      xp += practiceXpByLemma[lemma] ?? 0;
    }
    return xp;
  }

  MissionXpBreakdown operator +(MissionXpBreakdown other) => MissionXpBreakdown(
    chat: chat + other.chat,
    speaking: speaking + other.speaking,
    goals: goals + other.goals,
    practice: practice + other.practice,
  );
}

/// How much of a course is done: [earned] is the number of its Missions the
/// learner has completed, [total] the number that can be — so earned/total is
/// the full plan's progress fraction. Not the learner's stars
/// ([ProgressionResolution.stars]).
class QuestStarSummary {
  final int earned;
  final int total;

  const QuestStarSummary({required this.earned, required this.total});

  double get fraction => total <= 0 ? 0 : (earned / total).clamp(0.0, 1.0);
}

/// One in-scope quest: its ordered Mission sequence, the resolved anchor (the
/// Mission the learner most needs next), and a position lookup for the gradient.
class QuestProgress {
  /// The key a per-course surface looks itself up by
  /// ([ProgressionResolution.forCourse]) — the course ROOM id for joined
  /// courses, or the quest uuid for scoped/preview outlines with no room. Two
  /// courses built from one quest carry distinct room ids, which is what keeps
  /// their rollups from crossing (#8087).
  final String courseId;

  /// The quest (course-plan) uuid this entry resolved from. The second key:
  /// entries for two rooms of ONE quest share it, and [missionGradient] counts
  /// each quest once by grouping on it.
  final String questId;

  final List<String> orderedMissionIds;

  /// The anchor (next) Mission: the one the class is on until it is complete,
  /// else the first in course order that is not ([_learnerOrder]). Null when
  /// there is no next step — every scored Mission complete, or none scored at
  /// all.
  final String? anchorMissionId;

  /// Each Mission's place in the order the learner takes them
  /// ([_learnerOrder]), which [missionGradient] measures along.
  final Map<String, int> indexByMission;

  /// Each Mission's rollup in this course: the learner's one total on it
  /// against this course's own number.
  ///
  /// Holds only the quest's **scored** Missions — those the outline gives at
  /// least one activity. A Mission with no activities offers no XP and the
  /// panel doesn't render it at all (#7114). [orderedMissionIds] still carries
  /// the full sequence, so gradient distances are unaffected.
  final Map<String, MissionProgress> rollup;

  const QuestProgress({
    required this.courseId,
    required this.questId,
    required this.orderedMissionIds,
    required this.anchorMissionId,
    required this.indexByMission,
    required this.rollup,
  });

  /// This quest's own next-Mission contribution for an activity carrying
  /// [refs]: 1.0 at the anchor Mission, decaying linearly to 0 over
  /// [kBandFalloffMissions] Missions further along, 0 for a Mission that is
  /// already satisfied or sits before the anchor. Unclamped — the caller caps
  /// it at [kBandCeiling], which is where the cross-quest sum saturates.
  double missionGradient(Set<String> refs) {
    final anchor = anchorMissionId;
    if (anchor == null) return 0;
    final anchorIdx = indexByMission[anchor];
    if (anchorIdx == null) return 0;
    var contribution = 0.0;
    for (final ref in refs) {
      final idx = indexByMission[ref];
      if (idx == null) continue; // ref not part of this quest
      // Satisfied -> ~0, judged against THIS quest's own rollup: a Mission
      // finished in one course must not silence it in another.
      if (rollup[ref]?.satisfied ?? false) continue;
      final distance = idx - anchorIdx;
      if (distance < 0) continue; // a Mission before the anchor
      final refContribution = 1.0 - distance / kBandFalloffMissions;
      if (refContribution > 0) contribution += refContribution;
    }
    return contribution;
  }

  /// This quest's star summary: completed Missions over scored Missions.
  ///
  /// Computed here, from [rollup], on purpose — callers do NOT pass a Mission
  /// list. When they did, the course panel filtered to Missions with activities
  /// while the header counted every LO in the quest, so hidden activity-less
  /// Missions inflated the denominator (#7663). One owner for "which Missions
  /// count" means a caller can no longer disagree with the panel.
  QuestStarSummary get starSummary => QuestStarSummary(
    earned: rollup.values.where((p) => p.satisfied).length,
    total: rollup.length,
  );

  /// The Mission a learner should work on now: the anchor's rollup, or null
  /// when there is no anchor (unresolved, or every Mission complete).
  MissionProgress? get anchorProgress =>
      anchorMissionId == null ? null : rollup[anchorMissionId!];
}

/// The shared resolution: one [QuestProgress] per in-scope quest, each with its
/// own Mission rollup. Consumers read [missionGradient] to score an activity's
/// relevance toward the learner's frontier, or [forCourse] to read a single
/// course's star numbers.
class ProgressionResolution {
  /// One entry per in-scope quest, each carrying its resolved anchor and its
  /// own per-Mission rollup. A Mission's XP is the same in each; what it is
  /// counted against is the course's ([QuestProgress.rollup]).
  final List<QuestProgress> quests;

  /// The learner's one total on each Mission, and the courses it was taken
  /// over.
  final CanDoTotals totals;

  /// The learner's best on each Mission in the current language, and their
  /// stars: theirs, not any course's, so the analytics bar counts these.
  final CanDoStars stars;

  const ProgressionResolution({
    required this.quests,
    this.totals = CanDoTotals.none,
    this.stars = CanDoStars.none,
  });

  /// Fail-soft: a surface that asks before the resolver is built (or a learner
  /// with no in-scope quest) gets a neutral band, never a wall.
  static const ProgressionResolution empty = ProgressionResolution(quests: []);

  /// This course's resolved quest, or null when it isn't in scope (not joined,
  /// or the resolution hasn't landed). Callers fail soft on null rather than
  /// falling back to another course's numbers.
  QuestProgress? forCourse(String? courseId) {
    if (courseId == null) return null;
    for (final quest in quests) {
      if (quest.courseId == courseId) return quest;
    }
    return null;
  }

  /// How many of [courseId]'s Missions are complete in it, from that course's
  /// own rollup. Null when the course isn't in scope (a preview, or
  /// before the resolution lands); the header then renders its muted empty bar
  /// rather than a denominator invented from default thresholds.
  QuestStarSummary? questStars(String? courseId) =>
      forCourse(courseId)?.starSummary;

  /// The next-Mission gradient (0..[kBandCeiling]) for an activity carrying
  /// [objectiveRefs]: 1.0 at a quest's anchor Mission, decaying linearly to 0
  /// over [kBandFalloffMissions] Missions further along, ~0 for an already
  /// satisfied Mission or a Mission before the anchor. Contributions SUM across
  /// every in-scope QUEST (so an activity advancing several quests' unfinished
  /// Missions ranks higher) and saturate at the ceiling — a quest joined in
  /// more than one course room contributes once, at its strongest per-room
  /// value, never once per room (#8087). Outside any quest the activity's refs
  /// match nothing and this is 0 — the consumer then ranks it on plain
  /// level/L2 fit. See world-map.instructions.md Priority matrix.
  double missionGradient(Iterable<String> objectiveRefs) {
    if (quests.isEmpty) return 0;
    final refs = objectiveRefs.toSet();
    if (refs.isEmpty) return 0;

    // Grouped by questId so two rooms of one quest can't double-count. MAX
    // (not first-wins) because the rooms can diverge via pins: a Mission
    // satisfied in room A may still be room B's genuine next step, so the
    // strongest signal stands — and max is order-independent, where [quests]
    // order (rebuild completion order) is not.
    final bestByQuest = <String, double>{};
    for (final quest in quests) {
      final contribution = quest.missionGradient(refs);
      final best = bestByQuest[quest.questId];
      if (best == null || contribution > best) {
        bestByQuest[quest.questId] = contribution;
      }
    }
    var total = 0.0;
    for (final contribution in bestByQuest.values) {
      total += contribution;
    }
    return total.clamp(0.0, kBandCeiling);
  }
}

/// Resolve progression in each in-scope quest's [outlines] from the learner's
/// one total on each Mission ([totals]) and their best ([stars]). Pure.
/// In-scope quests are the learner's joined courses by default, or whatever the
/// world map's quest filter selects — the caller decides which outlines to
/// pass; this only resolves them. [now], the current time by default, decides
/// which due dates are still ahead.
ProgressionResolution resolveProgression({
  required Iterable<CourseLoOutline> outlines,
  required CanDoTotals totals,
  CanDoStars stars = CanDoStars.none,
  DateTime? now,
}) {
  final quests = <QuestProgress>[];

  for (final outline in outlines) {
    final seq = outline.orderedLoIds;
    if (seq.isEmpty) continue;

    final rollup = {
      for (final missionId in seq)
        // A Mission the outline gives NO activities has nothing to play, and
        // the panel doesn't render it (#7114). Leave it out of the rollup
        // entirely rather than scoring it: counting it would add a Mission to
        // the denominator that no content backs (#7663).
        if (outline.activityIdsByLo[missionId]?.isNotEmpty ?? false)
          missionId: MissionProgress(
            breakdown: totals.xpOf(missionId),
            recordedBest: stars.bestXpOf(missionId),
            recordedStars: stars.starsOf(missionId),
            threshold: outline.xpToComplete,
          ),
    };

    final order = _learnerOrder(outline, rollup, now ?? DateTime.now());
    quests.add(
      QuestProgress(
        courseId: outline.courseId,
        // Legacy/scoped outlines carry no separate questId; falling back to
        // courseId gives each its own dedupe group — exactly the pre-#8087
        // behavior.
        questId: outline.questId ?? outline.courseId,
        orderedMissionIds: seq,
        anchorMissionId: _anchorFor(order, rollup),
        indexByMission: {for (var i = 0; i < order.length; i++) order[i]: i},
        rollup: rollup,
      ),
    );
  }

  return ProgressionResolution(quests: quests, totals: totals, stars: stars);
}

/// The order the learner takes [outline]'s Missions in: the course's own, with
/// the Mission the class is on at [now] moved ahead of any they missed until it
/// is complete (#9504). The class is never on a Mission absent from [rollup]:
/// it has nothing to play, and the course page doesn't show it.
List<String> _learnerOrder(
  CourseLoOutline outline,
  Map<String, MissionProgress> rollup,
  DateTime now,
) {
  final seq = outline.orderedLoIds;
  final scored = seq.where(rollup.containsKey).toList();
  final classIndex = CourseLoOutline.firstStillDue([
    for (final missionId in scored) outline.dueAtByLo[missionId],
  ], now);
  if (classIndex == null) return seq;
  final classMission = scored[classIndex];
  if (rollup[classMission]!.satisfied) return seq;
  final firstIncomplete = _anchorFor(seq, rollup);
  if (firstIncomplete == classMission) return seq;
  return [
    for (final missionId in seq)
      if (missionId == firstIncomplete) ...[
        classMission,
        missionId,
      ] else if (missionId != classMission)
        missionId,
  ];
}

/// The anchor (next) Mission for one quest's ordered [seq]: the first Mission
/// that is not complete. Null once every scored Mission is
/// complete — a finished quest has no next step, and naming one anyway
/// pointed the learner back at work already done (#8997).
///
/// Missions absent from [rollup] are unscored — the outline gives them no
/// activities — so they are skipped. Anchoring one would point the learner at a
/// Mission with nothing to play and, being unsatisfiable, would pin the anchor
/// there permanently. Null when the quest has no scored Mission at all.
String? _anchorFor(List<String> seq, Map<String, MissionProgress> rollup) {
  for (final missionId in seq) {
    final progress = rollup[missionId];
    if (progress == null) continue;
    if (!progress.satisfied) return missionId;
  }
  return null;
}

/// [outline]'s credited value per Can-Do, from one value per activity
/// ([perMember], already reduced per member: best session for stars, summed
/// sessions for XP). The crediting older sessions count by
/// ([CourseLoOutline.missionsCrediting]), as the parity fixture shared with
/// the dashboard server pins it.
///
/// Includes a Can-Do whose activities are all hidden: nothing shows for it,
/// but its credit is real and stays reported. (The rollup above leaves such a
/// Can-Do out because the panel does not render it, #7114.)
Map<String, num> creditedByMission(
  CourseLoOutline outline,
  Map<String, num> perMember,
) {
  final credited = outline.credit.creditedBy(perMember);
  return {
    for (final entry in outline.activityIdsByLo.entries)
      if (entry.value.isNotEmpty ||
          (outline.credit.removedByLo[entry.key]?.isNotEmpty ?? false))
        entry.key: creditedForMission(
          shownIds: entry.value,
          loId: entry.key,
          credit: outline.credit,
          credited: credited,
        ),
  };
}

/// [outline]'s credited value across the whole course, removed Can-Dos
/// included: the client counterpart of the dashboard's course total. No screen
/// reads it yet.
num creditedCourseTotal(CourseLoOutline outline, Map<String, num> perMember) =>
    creditedForCourse(
      shownIds: {for (final ids in outline.activityIdsByLo.values) ...ids},
      credit: outline.credit,
      credited: outline.credit.creditedBy(perMember),
    );
