import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/activity_sessions/activity_media_block.dart';
import 'package:fluffychat/features/activity_sessions/activity_media_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/connection_status/device_offline_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/payload_client/payload_client.dart';
import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/activity_v2_mapper.dart';
import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/network/concurrent_read_limit.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/urls.dart';
import 'package:fluffychat/pangea/common/utils/confirmed_removed_cache.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A quest plan id that no longer resolves in the CMS (confirmed 404). A known
/// benign state — old course rooms keep referencing removed quests — which
/// callers render as a known state. [QuestRepo.quest] owns its one report:
/// once per quest id per session, at warning, at the actual fetch (#8691) —
/// callers never re-report it. The `toString()` matters: without it, any
/// report arrives in Sentry as `Instance of 'MissingQuestException'`
/// (CLIENT-DQC, #8094).
class MissingQuestException implements Exception {
  @override
  String toString() =>
      'MissingQuestException: quest plan not found in CMS (confirmed 404)';
}

/// A quest plan that loaded with no activities to show. The plan exists, so
/// this is never a [MissingQuestException]; the course panel says the course
/// has no activities yet (#9902).
class EmptyQuestException implements Exception {
  @override
  String toString() =>
      'EmptyQuestException: quest plan loaded with no activities to show';
}

/// Severity for a course outline that failed to resolve during the objective
/// cache rebuild. [MissingQuestException] is a state this repo already
/// classified benign — [quest] returns it without reporting, and the course
/// panel renders it as a known state — so re-reporting it at `error`
/// re-severitized a handled condition (CLIENT-DQC, #8094). It still reports at
/// `warning` (once per course per session) because a dropped course blanks
/// relevance banding with no other visible signal. Everything else takes the
/// level the repo gives that failure (see the last paragraph).
///
/// [RateLimitedException] never reaches this function: [reportCourseOutlineFailure]
/// short-circuits on it before computing a level at all, because
/// [activityReadPause] already reported that suppression once for this
/// activation (client#8507) — deciding a severity here would just be for a
/// report that never happens.
///
/// Lives beside the exception it classifies, not at a call site: BOTH rebuild
/// reporters — the world map's and the course panel's — share one throttle key,
/// so whichever runs first is the one that reports. While only the map applied
/// this rule, that race decided the severity: the same missing quest arrived at
/// `warning` or at `error` depending on which surface the learner opened first
/// (#8470). Severity is a property of the failure, decided in the repo layer
/// (repos-and-error-handling.instructions.md § Severity policy).
///
/// Since #8691, [reportCourseOutlineFailure] short-circuits
/// [MissingQuestException] before computing a level — [QuestRepo.quest] owns
/// that report now. The warning branch stays as the classification any other
/// reporter of this exception must keep to. Any other failure takes the level
/// the repo reported it at ([PangeaHttpException.severityOf]), so a listing
/// read with no answer is a warning here too (#9864).
SentryLevel courseOutlineErrorLevel(Object error) =>
    error is MissingQuestException
    ? SentryLevel.warning
    : PangeaHttpException.severityOf(error);

/// The single home of the rule for which of a Mission's [available] activity
/// ids a quest shows (org quests doc, client#7748): the [pinned] ids, else
/// the plan's [selected] ids (the quest entry's `activity_ids`), else
/// [available] unchanged. Each applies only when it names an activity in
/// [available]: no pin, an empty pin, or a pin whose ids are all stale falls
/// through to the plan's selection, and the selection likewise, so neither
/// can make a Mission unsatisfiable. Pinned ids keep [available]'s order;
/// selected ids keep the selection's. Every caller passes no pins: a course's
/// pins only seed the list it is saved with (`CourseMissionsEvent.snapshotOf`,
/// through [chosenActivityIds]). Consumers: [QuestOutline.restrictedTo] and
/// the course-scoped map's marker filter.
Set<String> effectivePinnedActivityIds(
  Set<String> available,
  List<String>? pinned, {
  List<String>? selected,
}) => chosenActivityIds(available, pinned, selected: selected) ?? available;

/// The ids [effectivePinnedActivityIds] takes from a person's choice: the
/// [pinned] ones in [available], else the [selected] ones; null when neither
/// names an activity in [available].
Set<String>? chosenActivityIds(
  Set<String> available,
  List<String>? pinned, {
  List<String>? selected,
}) {
  final byPin = available.intersection({...?pinned});
  if (byPin.isNotEmpty) return byPin;
  final bySelection = {
    for (final id in selected ?? const <String>[])
      if (available.contains(id)) id,
  };
  return bySelection.isEmpty ? null : bySelection;
}

/// An activity in a quest outline: its id plus the full plan, so the card
/// renders and a session can open without a refetch.
class QuestActivity {
  final String activityId;
  final ActivityPlanModel plan;

  /// The plan's text is still the original and the page is waiting for its
  /// translation ([QuestOutline.markTranslating]).
  final bool translating;

  const QuestActivity({
    required this.activityId,
    required this.plan,
    this.translating = false,
  });
}

/// A course's own note, due date and city for one Mission, from its copy
/// (`pangea.course_missions`, content-studio.instructions.md; org quests doc,
/// "A course is a trip"). [timeZone] is the course's IANA zone the due date is
/// shown in; null shows it in the viewer's own zone. The due date decides
/// which Mission comes next (quests.instructions.md); on a dated trip it is
/// also the day the course moves on from the Mission's city. [city] is the
/// listed city the Mission's pins fall under, null on a version 1 copy or when
/// no pin falls under a listed city.
class MissionPacing {
  final String? note;
  final DateTime? dueAt;

  /// When the Can-Do starts (the previous one's end, or the course's start);
  /// null when that is not known.
  final DateTime? startAt;
  final String? timeZone;
  final MissionCity? city;
  const MissionPacing({
    this.note,
    this.dueAt,
    this.startAt,
    this.timeZone,
    this.city,
  });

  bool get isEmpty => note == null && dueAt == null && city == null;
}

/// What a version 2 copy says about the course as a trip (org quests doc,
/// "Progression"): its first day when it runs by the calendar, else null for
/// a course that runs by each student's progress.
class CourseTrip {
  final DateTime? startDate;
  final String? timeZone;
  const CourseTrip({this.startDate, this.timeZone});

  bool get isDated => startDate != null;
}

/// A Learning Objective (Mission) with the activities that satisfy it, in
/// quest order. A learner advances by completing any activity in the bucket.
class QuestObjectiveGroup {
  final LearningObjective objective;
  final List<QuestActivity> activities;

  /// The course's note and due date for this Mission, from its copy; for the
  /// shared quest and a course without a copy, the plan's note. Null when
  /// there is neither.
  final MissionPacing? pacing;

  /// What the course credits to this Mission beyond [activities]: family
  /// copies and hidden activities. [CourseCredit.none] for the shared quest.
  /// Mission XP readers sum through it (activity_family.dart).
  final CourseCredit credit;

  /// The Mission's hidden activities the listing still returns. Not shown, but
  /// the words they taught still count toward practice XP ([creditedLemmas]),
  /// so hiding or swapping an activity never lowers a Mission's XP.
  final List<QuestActivity> hiddenActivities;

  /// The statement is still the original and the page is waiting for its
  /// translation ([QuestOutline.markTranslating]).
  final bool translating;
  const QuestObjectiveGroup({
    required this.objective,
    required this.activities,
    this.pacing,
    this.credit = CourseCredit.none,
    this.hiddenActivities = const [],
    this.translating = false,
  });

  QuestObjectiveGroup withActivities(
    List<QuestActivity> activities, {
    bool? translating,
  }) => QuestObjectiveGroup(
    objective: objective,
    activities: activities,
    pacing: pacing,
    credit: credit,
    hiddenActivities: hiddenActivities,
    translating: translating ?? this.translating,
  );

  /// The Mission's target vocabulary: every suggested word across its
  /// activities, once per lemma ([lemmaKey]). What its Practice drills.
  List<Vocab> get vocab {
    final byLemma = <String, Vocab>{};
    for (final activity in activities) {
      for (final word in activity.plan.vocab) {
        byLemma.putIfAbsent(lemmaKey(word.lemma), () => word);
      }
    }
    return byLemma.values.toList();
  }

  /// The Mission's word list as [lemmaKey]s — what practice outside a
  /// session credits it by.
  Set<String> get lemmas => {for (final word in vocab) lemmaKey(word.lemma)};

  /// [lemmas] plus the words of the hidden activities: what practice outside
  /// a session credits this Mission by.
  Set<String> get creditedLemmas => {
    ...lemmas,
    for (final activity in hiddenActivities)
      for (final word in activity.plan.vocab) lemmaKey(word.lemma),
  };

  /// The one normal form a lemma is matched in across plans, practice and
  /// the learner's uses.
  static String lemmaKey(String lemma) => lemma.toLowerCase();
}

/// A fully-resolved quest for the outline UI: the quest plus its objective
/// groups, in order.
class QuestOutline {
  final QuestPlan quest;
  final List<QuestObjectiveGroup> groups;

  /// Groups for Can-Dos the listing returned beyond the quest's own sequence
  /// (a Can-Do a teacher added to one course). Held apart from [groups] so
  /// every reader of the shared quest is unchanged; only a course whose
  /// Can-Do list names such a Can-Do ([forRules]) shows it.
  final List<QuestObjectiveGroup> addedGroups;

  /// Each listed activity's family (`family_ids`: the root plus every copy,
  /// any course). Absent for an activity with no copies.
  final Map<String, List<String>> familyIdsByActivity;

  /// What the course this outline was built for credits; [CourseCredit.none]
  /// for the shared quest and for a course without a copy.
  final CourseCredit credit;

  /// The course as a trip, from a version 2 copy; null for the shared quest
  /// and for a course whose copy is version 1 (not yet sliced into cities).
  final CourseTrip? trip;

  /// A map card for every activity in the listing, placed or not: what a
  /// course shows is decided over the whole listing
  /// ([restrictCardsForCourse]), and the map keeps the placed ones.
  final List<QuestActivityCard> listedCards;

  const QuestOutline({
    required this.quest,
    required this.groups,
    this.addedGroups = const [],
    this.familyIdsByActivity = const {},
    this.credit = CourseCredit.none,
    this.trip,
    this.listedCards = const [],
  });

  /// How many listed activities' and Can-Dos' translations are still on their
  /// way.
  int get translationsPending =>
      listedCards.where((card) => card.translationPending).length +
      canDosPending.length;

  /// The ids of the listed Can-Dos whose translations are still on their way.
  Set<String> get canDosPending => {
    for (final group in [...groups, ...addedGroups])
      if (group.objective.translationPending) group.objective.id,
  };

  /// A copy whose activities and Can-Dos still waiting for their translation
  /// say so ([QuestActivity.translating], [QuestObjectiveGroup.translating]).
  /// For a page that is reading them again; the outline in memory never says
  /// it, since nothing may be reading.
  QuestOutline markTranslating() {
    final waiting = {
      for (final card in listedCards)
        if (card.translationPending) card.activityId,
    };
    if (waiting.isEmpty && canDosPending.isEmpty) return this;
    return withCourse(
      groups: [
        for (final group in groups)
          group.withActivities([
            for (final activity in group.activities)
              waiting.contains(activity.activityId)
                  ? QuestActivity(
                      activityId: activity.activityId,
                      plan: activity.plan,
                      translating: true,
                    )
                  : activity,
          ], translating: group.objective.translationPending),
      ],
    );
  }

  /// This outline with [groups], [quest], [credit] and [trip] replaced and
  /// everything else carried over — so a transform never silently drops
  /// listing data.
  QuestOutline withCourse({
    QuestPlan? quest,
    List<QuestObjectiveGroup>? groups,
    CourseCredit? credit,
    CourseTrip? trip,
  }) => QuestOutline(
    quest: quest ?? this.quest,
    groups: groups ?? this.groups,
    addedGroups: addedGroups,
    familyIdsByActivity: familyIdsByActivity,
    credit: credit ?? this.credit,
    trip: trip ?? this.trip,
    listedCards: listedCards,
  );

  /// A copy with each Mission's activities filtered to [pinnedByObjective]'s
  /// ids for it, else to the plan's selection for it, by the fail-open rule in
  /// [effectivePinnedActivityIds] (org quests doc; client#7748). Its one
  /// caller passes no pins: it is the quest as it shows with no course, since
  /// a course shows its own list (`forRules`). A PURE COPY: the outline cache
  /// is shared across courses built from the same quest, so this never mutates
  /// the source.
  QuestOutline restrictedTo(Map<String, List<String>>? pinnedByObjective) {
    final pins = pinnedByObjective ?? const <String, List<String>>{};
    final selections = quest.activitySelections;
    if (pins.isEmpty && selections.isEmpty) return this;
    return withCourse(
      groups: [
        for (final group in groups)
          _restrictGroup(
            group,
            pins[group.objective.id],
            selections[group.objective.id],
          ),
      ],
    );
  }

  static QuestObjectiveGroup _restrictGroup(
    QuestObjectiveGroup group,
    List<String>? pinned,
    List<String>? selected,
  ) {
    final byId = {for (final a in group.activities) a.activityId: a};
    final allowed = effectivePinnedActivityIds(
      byId.keys.toSet(),
      pinned,
      selected: selected,
    );
    final shown = [for (final id in allowed) byId[id]!];
    if (listEquals(shown, group.activities)) return group;
    return group.withActivities(shown);
  }

  /// Project this outline into the pure [CourseLoOutline] the progression gate
  /// consumes: the quest's ordered objective ids, and per objective the set of
  /// activity ids that satisfy it. [xpToComplete] carries the course's teacher
  /// override (defaults to the standard threshold). The single home for this
  /// mapping — the joined-course cache and the activity-session lock both use it.
  CourseLoOutline toCourseLoOutline({
    int xpToComplete = kDefaultXpToCompleteObjective,
  }) => CourseLoOutline(
    // The quest id serves as the scoping key here — right for scoped/preview
    // outlines that have no room. The joined-course cache re-keys courseId to
    // the course room id (unique per course) so two courses built from one
    // quest stay distinct (#8087); questId survives that re-key for the
    // world-map band's per-quest dedupe.
    courseId: quest.id,
    questId: quest.id,
    orderedLoIds: quest.learningObjectiveIds,
    activityIdsByLo: {
      for (final group in groups)
        group.objective.id: group.activities.map((a) => a.activityId).toSet(),
    },
    lemmasByLo: {
      for (final group in groups) group.objective.id: group.creditedLemmas,
    },
    xpToComplete: xpToComplete,
    credit: credit,
    dueAtByLo: {
      for (final group in groups) group.objective.id: ?group.pacing?.dueAt,
    },
  );
}

/// v3 read layer for quests / learning-objectives / activities-v2.
///
/// The quest row is read from the CMS directly (Matrix Bearer auth): it is
/// per-L1 content, so a direct read is already in its own language. Mission
/// text and activity cards come from choreo's course outline read in the
/// resolved display language — localized text is a join, and a direct
/// `learning-objectives` read could only ever return canonical English, which
/// is what the course page showed every learner until #8577.
///
/// Deliberately NOT modeled on the v1 course-plan fan-out (plan → localized
/// courses → topics → locations → activities, five sequential round-trips):
///  - an outline is **two flat reads** — the quest, then the choreo outline
///    read (the quest's Missions and all its activities at once);
///  - map pins are **one** thin read off the activities' own coordinates (no
///    topic/location join, no ring-offset hack).
class QuestRepo {
  static const String _questPlansKey = 'quest-plans';

  /// Test seam: the removed-verdict clock. Retention is wall-clock, so tests
  /// would otherwise need real delays.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Quest ids the CMS confirmed removed (404) — the cross-session half of
  /// the gate whose in-session half is [_outlineCache]'s memoized
  /// [MissingQuestException]. Without it every NEW session re-fetched and
  /// re-reported every known-dead quest id once per course room (Sentry
  /// CLIENT-EFH + CLIENT-CY3, #8691), the same loop [ActivityPlanRepo] closed
  /// for activities. One verdict space for both this repo and
  /// [QuestPlansRepo]: both read the same `quest-plans` collection by id.
  ///
  /// Mutable so a test can swap in a fresh instance over the same box — the
  /// "next app session" seam ([newRemovedQuestsCache]). Production code never
  /// reassigns it.
  static ConfirmedRemovedCache removedQuests = newRemovedQuestsCache();

  /// The one place the removed-verdict cache is configured, so the test
  /// restart seam cannot drift from production's parameters.
  @visibleForTesting
  static ConfirmedRemovedCache newRemovedQuestsCache() => ConfirmedRemovedCache(
    boxName: 'quest_removed_storage',
    storageKey: 'confirmed_removed_ids',
    retention: const Duration(hours: 24),
    now: () => QuestRepo.now(),
  );

  /// The most `extra_lo_ids` one listing read accepts.
  static const int extraLoIdsPerRead = 30;

  /// The most `activity_ids` one listing read accepts.
  static const int activityIdsPerRead = 3000;

  /// The longest id, once trimmed, a listing read accepts. Choreo refuses the
  /// whole read (422) for a longer or blank one in either list.
  static const int maxIdLength = 200;

  /// The ids of [ids] a listing read accepts ([maxIdLength]). A course's list
  /// or pins can hold an id no activity or Can-Do has, such as a blank one,
  /// and sending it would fail every read of that course. It could never be
  /// listed, so leaving it out changes nothing the course shows.
  static List<String> _readableIds(Iterable<String> ids) => ids.where((id) {
    final trimmed = id.trim();
    return trimmed.isNotEmpty && trimmed.length <= maxIdLength;
  }).toList();

  /// The Can-Dos of a course record that [questLoIds] does not carry, in a
  /// stable order: what to ask for as `extra_lo_ids`. More than one read's
  /// worth is asked for over several reads ([_questOutlineBodies]).
  static List<String> extraLoIdsFor(
    Set<String> courseLoIds,
    Iterable<String> questLoIds,
  ) {
    final inQuest = questLoIds.toSet();
    return courseLoIds.where((id) => !inQuest.contains(id)).toList()..sort();
  }

  /// The listing body for [questId], over as many reads as [extraLoIds]
  /// ([extraLoIdsPerRead] each) and [activityIds] ([activityIdsPerRead] each)
  /// need, merged: the Can-Dos of every read, and every activity (a repeat
  /// across reads is dropped by id downstream). Every group of Can-Dos is read
  /// with every group of activities, since a read lists an activity it asks
  /// for only under a Can-Do it also asks for. The first failed read is the
  /// result. Ids no read accepts are left out and reported once
  /// ([_readableIds]).
  static Future<Result<Map<String, dynamic>>> _questOutlineBodies(
    String questId, {
    required String l1,
    String? courseRoomId,
    List<String> extraLoIds = const [],
    Set<String> activityIds = const {},
  }) async {
    final loIdsToRead = _readableIds(extraLoIds);
    final idsToRead = _readableIds(activityIds);
    final unreadable =
        extraLoIds.length -
        loIdsToRead.length +
        activityIds.length -
        idsToRead.length;
    if (unreadable > 0) {
      ErrorHandler.logErrorOnce(
        key: 'quest-listing-unreadable-ids:$questId:${courseRoomId ?? ''}',
        e: 'A course list names ids the activity listing refuses',
        s: StackTrace.current,
        data: {
          'quest_id': questId,
          'course_room_id': ?courseRoomId,
          'unreadable_ids': unreadable,
        },
        level: SentryLevel.warning,
      );
    }
    Map<String, dynamic>? merged;
    for (final loIds in _perRead(loIdsToRead, extraLoIdsPerRead)) {
      for (final ids in _perRead(idsToRead, activityIdsPerRead)) {
        final result = await _questOutlineBody(
          questId,
          l1: l1,
          courseRoomId: courseRoomId,
          extraLoIds: loIds,
          activityIds: ids,
        );
        final body = result.result;
        if (body == null) return result;
        if (merged == null) {
          merged = {...body};
        } else {
          _addListing(merged, body);
        }
      }
    }
    return Result.value(merged!);
  }

  /// [ids] in groups of at most [perRead], or one empty group when there are
  /// none, so the read is still made.
  static List<List<String>> _perRead(Iterable<String> ids, int perRead) {
    final groups = ids.slices(perRead).toList();
    return groups.isEmpty ? const [<String>[]] : groups;
  }

  /// Adds [more]'s Can-Dos and activities after [listing]'s own.
  static void _addListing(
    Map<String, dynamic> listing,
    Map<String, dynamic> more,
  ) {
    for (final key in const ['missions', 'activities']) {
      final added = more[key];
      if (added is List) {
        listing[key] = [
          if (listing[key] is List) ...(listing[key] as List),
          ...added,
        ];
      }
    }
  }

  /// Parse the choreo outline body's `missions` into Missions keyed by id —
  /// each `{lo_id, objective, theme, cefr_level, ...}` with `objective` already
  /// in the display language the read asked for (#8577). A Mission the server
  /// could not resolve is simply absent; the caller falls back to the bare
  /// step the quest row already holds.
  @visibleForTesting
  static Map<String, LearningObjective> questMissionsFromJson(dynamic decoded) {
    if (decoded is! Map) return const {};
    final list = decoded['missions'];
    if (list is! List) return const {};
    final out = <String, LearningObjective>{};
    for (final e in list) {
      if (e is! Map) continue;
      final mission = LearningObjective.fromOutlineJson(
        e.cast<String, dynamic>(),
      );
      if (mission != null) out[mission.id] = mission;
    }
    return out;
  }

  /// Parse the choreo `/choreo/quests/{id}/activities` answer into its raw
  /// activity entries (`{plan, version_id, learning_objective_refs}` maps).
  /// Canonical-only filtering, translation-row exclusion, and hidden/private
  /// gating all happen server-side now — the client no longer builds an
  /// activities-v2 `where` at all (see pangeachat/.github
  /// activities.instructions.md § Ownership, visibility, and removal).
  @visibleForTesting
  static List<Map<String, dynamic>> questActivityEntriesFromJson(
    dynamic decoded,
  ) {
    if (decoded is! Map) return const [];
    final list = decoded['activities'];
    if (list is! List) return const [];
    return [
      for (final e in list)
        if (e is Map) e.cast<String, dynamic>(),
    ];
  }

  /// Adapt one choreo entry to the CMS-doc shape [QuestActivityCard.fromJson]
  /// and [activityPlanFromV2] already parse, so both consumers keep one parser.
  @visibleForTesting
  static Map<String, dynamic> cmsDocShapeFromEntry(Map<String, dynamic> entry) {
    return {
      'res': {'plan': entry['plan']},
      'learningObjectiveRefs': entry['learning_objective_refs'] ?? const [],
      // The plan's canonical content-signature, so a session opened straight
      // from the outline pins its version without a refetch (the same token
      // GET /v2/activity/{id} returns).
      'version_id': entry['version_id'],
      // The course map tells a course's activity copy from its original by
      // it (QuestActivityCard.familyIds).
      'family_ids': entry['family_ids'],
      'translation_pending': entry['translation_pending'],
    };
  }

  /// Test seam for [displayL1]: the outline cache must be keyed by the
  /// resolved display language, and tests have no [MatrixState] to flip.
  @visibleForTesting
  static String? debugDisplayL1;

  /// The viewer's display language (L2 when the "app in target language"
  /// toggle is on, else L1), sent as the quest-activities read's `l1` param so
  /// card text follows the toggle (#8577). `'en'` covers a not-yet-initialized
  /// controller — the read itself still fails safely through its try/catch —
  /// and a user with no languages set, matching `ActivityPlanRepo`.
  ///
  /// Public because [outline]'s cache key is not the only thing that has to
  /// agree with it: `QuestObjectivesLoader` compares the language its current
  /// outline was read in against this value to decide whether a profile change
  /// invalidated it (#9151). A second definition of "the display language" is
  /// exactly how that comparison would drift from the key it guards.
  static String get displayL1 =>
      debugDisplayL1 ??
      (MatrixState.isPangeaControllerInitialized
          ? MatrixState.pangeaController.userController.displayLanguageCode ??
                'en'
          : 'en');

  /// Repo-wide pause after choreo rate-limits the activity reads (#8360).
  ///
  /// The activity-read pause, by its name here. [RateLimitPause.choreoReads] is
  /// the instance and carries the reasoning: every read the server meters on one
  /// budget shares one pause, so a 429 earned by the quest listing also stops
  /// the bbox query and the activity-plan reads, which used to run on until they
  /// earned their own.
  static RateLimitPause get activityReadPause => RateLimitPause.choreoReads;

  /// The choreo course outline body — the quest's Missions in the display
  /// language plus its activities, from the membership-aware read that may
  /// include the quest owner's private activities when [courseRoomId] names a
  /// course the caller has joined.
  ///
  /// [activityIds] is every activity the course's list names, so the listing
  /// never cuts the course to the quest's choices (#9864).
  ///
  /// Returns a [RateLimitedException] WITHOUT asking while
  /// [activityReadPause] is running. The 429 that started the pause was
  /// already captured once, so the suppression itself reports separately
  /// at `info` via [RateLimitPause.reportSuppressionOnce] — once per
  /// activation, not once per suppressed read (client#8507).
  static Future<Result<Map<String, dynamic>>> _questOutlineBody(
    String questId, {
    required String l1,
    String? courseRoomId,
    List<String> extraLoIds = const [],
    List<String> activityIds = const [],
  }) async {
    if (activityReadPause.isPaused) {
      activityReadPause.reportSuppressionOnce({
        'quest_id': questId,
        'course_room_id': ?courseRoomId,
      });
      return Result.error(RateLimitedException());
    }
    try {
      final inCourse = courseRoomId != null && courseRoomId.isNotEmpty;
      final requests = Requests(
        accessToken: MatrixState.pangeaController.userController.accessToken,
      );
      // A body, not a query: a course's list can name thousands of ids.
      final response = await requests
          .post(
            url: PApiUrls.questActivities(questId),
            body: {
              // Each Mission's statement and each plan's
              // title/description/learning-objective come back in this
              // language where a translation is stored, else in the original
              // while the server translates it (#8577). `version_id` is
              // computed over canonical content, so it is identical across
              // `l1` values and session pinning is unaffected.
              'l1': l1,
              // Without it the read waits for every Mission's translation.
              'defer_translation': true,
              if (inCourse) 'course_room_id': courseRoomId,
              // A member also gets the course's activity copies, so the
              // course's progress can be credited across every copy of an
              // activity. Honoured only for a member; ignored otherwise.
              if (inCourse) 'include_activity_copies': true,
              // The Can-Dos the course's list names beyond the quest's, for
              // anyone: a preview shows the list its members see (#9848).
              if (extraLoIds.isNotEmpty) 'extra_lo_ids': extraLoIds,
              if (activityIds.isNotEmpty) 'activity_ids': activityIds,
            },
            enrichBody: false,
          )
          .timeout(
            listingReadTimeout,
            onTimeout: () =>
                throw TimeoutException(requests.inFlight, listingReadTimeout),
          );
      if (response.statusCode != 200) {
        return Result.error(
          'quest activities fetch failed (${response.statusCode})',
        );
      }
      final decoded = jsonDecode(response.body);
      return Result.value(
        decoded is Map ? decoded.cast<String, dynamic>() : const {},
      );
    } catch (e, s) {
      // Before the report, so the pause is armed even if reporting throws.
      activityReadPause.recordFailure(e);
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"quest_id": questId},
        level: PangeaHttpException.severityOf(e),
      );
      return Result.error(e);
    }
  }

  /// Keep the first row per `activity_id`. Degraded data (a duplicate
  /// canonical, or an orphaned translation slipping past a filter) must never
  /// surface the same activity twice: duplicate ids render duplicate cards
  /// and, worse, duplicate `ValueKey`s in the world-map marker Stack — a hard
  /// crash (#7604). Last line of defense; [loAtL2Where] is the primary filter.
  @visibleForTesting
  static List<T> dedupeByActivityId<T>(List<T> rows, String Function(T) idOf) {
    final seen = <String>{};
    return [
      for (final row in rows)
        if (seen.add(idOf(row))) row,
    ];
  }

  static PayloadClient _client() => PayloadClient(
    baseUrl: Environment.cmsApi,
    accessToken: MatrixState.pangeaController.userController.accessToken,
  );

  /// Test seam for [quest]: answers it when set, without the CMS.
  @visibleForTesting
  static Future<Result<QuestPlan>> Function(String questId)? debugQuest;

  /// The quest with its ordered Learning Objective ids (one read). LO text is
  /// NOT populated by depth (Payload leaves the relationship-in-array a bare
  /// id); the outline read supplies it, in the display language.
  ///
  /// A confirmed 404 is answered from [removedQuests] without a request, and
  /// the repo owns its report — once per quest id per session, at warning,
  /// only on an actual fetch (so the persisted verdict caps it at one per
  /// retention window per user). [forceRefresh] bypasses the verdict: an
  /// explicit refresh must never be suppressed, and a success then clears it.
  static Future<Result<QuestPlan>> quest(
    String questId, {
    bool forceRefresh = false,
  }) async {
    if (debugQuest case final read?) return read(questId);
    if (!forceRefresh && await removedQuests.contains(questId)) {
      return Result.error(MissingQuestException());
    }
    try {
      final quest = await _client().findById(
        _questPlansKey,
        questId,
        (json) => QuestPlan.fromJson(json),
      );
      removedQuests.unmark(questId);
      return Result.value(quest);
    } catch (e, s) {
      if (PangeaHttpException.statusCodeOf(e) == 404) {
        removedQuests.mark(questId);
        ErrorHandler.logErrorOnce(
          key: 'quest-plan-404:$questId',
          e: MissingQuestException(),
          s: s,
          data: {"quest_id": questId},
          level: SentryLevel.warning,
        );
        return Result.error(MissingQuestException());
      }

      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"quest_id": questId},
        level: PangeaHttpException.severityOf(e),
      );
      return Result.error(e);
    }
  }

  /// The activity's own Learning Objective ids, attached to a saved session's
  /// outcome. Reads through the choreo activity fetch rather than CMS-direct —
  /// end-user CMS credentials can no longer read hidden rows, and this
  /// attribution must keep working for sessions on hidden activities
  /// (pangeachat/.github activities.instructions.md § Ownership, visibility,
  /// and removal).
  static Future<Result<List<String>>> activityLearningObjectiveRefs(
    String activityId,
  ) async {
    // The shared negative cache: the backend already confirmed this id gone
    // (this session or a prior one), so re-asking can only produce the same
    // 404 this method maps to "no refs" below (CLIENT-EB0, #8691).
    if (await ActivityPlanRepo.instance.isConfirmedRemoved(activityId)) {
      return Result.value(const []);
    }
    // Known offline, so no server can answer (#9883).
    if (ConnectionStatusController.instance.deviceOffline) {
      return Result.error(const DeviceOfflineException());
    }
    try {
      final response = await Requests(
        accessToken: MatrixState.pangeaController.userController.accessToken,
      ).get(url: PApiUrls.activityById(activityId));
      // A removed activity reads as "no refs", matching the previous
      // CMS-direct empty-find behavior.
      if (response.statusCode == 404) return Result.value(const []);
      if (response.statusCode != 200) {
        return Result.error('activity fetch failed (${response.statusCode})');
      }
      final decoded = jsonDecode(response.body);
      final refs = decoded is Map
          ? decoded['learning_objective_refs'] as List?
          : null;
      return Result.value((refs ?? const []).map((e) => e as String).toList());
    } catch (e, s) {
      if (PangeaHttpException.statusCodeOf(e) == 404) {
        return Result.value(const []);
      }
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"activity_id": activityId},
        level: PangeaHttpException.severityOf(e),
      );
      return Result.error(e);
    }
  }

  // The single-activity read moved to ActivityPlanRepo (choreo GET /v2/activity,
  // cached via BaseRepo) — see activity_plan_repo.dart.

  /// The course outline from one choreo read: the quest's Missions keyed by
  /// id, text in the display language, and its full activity plans, each
  /// paired with the LO ids it satisfies (for grouping). [courseRoomId]
  /// admits the quest owner's private activities when the caller is a joined
  /// member.
  static Future<
    Result<
      ({
        Map<String, LearningObjective> missions,
        List<
          ({ActivityPlanModel plan, List<String> refs, List<String> familyIds})
        >
        activities,
        List<QuestActivityCard> cards,
      })
    >
  >
  _questOutlineRead(
    String questId, {
    required String l1,
    String? courseRoomId,
    List<String> extraLoIds = const [],
    Set<String> activityIds = const {},
  }) async {
    try {
      final bodyResult = await _questOutlineBodies(
        questId,
        l1: l1,
        courseRoomId: courseRoomId,
        extraLoIds: extraLoIds,
        activityIds: activityIds,
      );
      final body = bodyResult.result;
      if (body == null) {
        return Result.error(
          bodyResult.error ?? "Failed to fetch quest activities",
        );
      }
      final missions = questMissionsFromJson(body);
      final listed = questActivityEntriesFromJson(body);
      final cards = dedupeByActivityId([
        for (final entry in listed)
          QuestActivityCard.fromJson(cmsDocShapeFromEntry(entry)),
      ], (card) => card.activityId);
      final entries = dedupeByActivityId(
        listed
            .map(
              (e) => (
                plan: activityPlanFromV2(cmsDocShapeFromEntry(e)),
                refs: ((e['learning_objective_refs'] as List? ?? const [])
                    .map((x) => x as String)
                    .toList()),
                familyIds: ((e['family_ids'] as List? ?? const [])
                    .whereType<String>()
                    .toList()),
              ),
            )
            .toList(),
        (e) => e.plan.activityId,
      );

      // Resolve all plans' media upload_ids → CDN URLs in one batched read.
      final resolved = await _withResolvedMedia(
        entries.map((e) => e.plan).toList(),
      );

      return Result.value((
        missions: missions,
        cards: cards,
        activities: [
          for (var i = 0; i < entries.length; i++)
            (
              plan: resolved[i],
              refs: entries[i].refs,
              familyIds: entries[i].familyIds,
            ),
        ],
      ));
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {},
        level: PangeaHttpException.severityOf(e),
      );
      return Result.error(e);
    }
  }

  /// Resolve every plan's media `upload_id`s to CDN URLs in ONE batched read,
  /// returning the plans with resolved media. `upload_id` is plain text on
  /// `activities-v2` (not a relationship), so a depth read never hydrates the
  /// URL — this second `media`-collection read is the contract. See org
  /// architecture.instructions.md.
  static Future<List<ActivityPlanModel>> _withResolvedMedia(
    List<ActivityPlanModel> plans,
  ) async {
    final ids = plans
        .expand((p) => p.media)
        .map((b) => b.uploadId)
        .whereType<String>()
        .toSet()
        .toList();
    if (ids.isEmpty) return plans;
    final resolved = await ActivityMediaRepo.resolve(ids);
    return plans
        .map((p) => p.withMedia(_applyResolved(p.media, resolved)))
        .toList();
  }

  static List<ActivityMediaBlock> _applyResolved(
    List<ActivityMediaBlock> media,
    Map<String, ResolvedMedia> resolved,
  ) => media.map((block) {
    final r = block.uploadId == null ? null : resolved[block.uploadId];
    return r == null
        ? block
        : block.copyWithResolved(
            resolvedUrl: r.url,
            resolvedThumbnailUrl: r.thumbnailUrl,
            resolvedMediumUrl: r.mediumUrl,
          );
  }).toList();

  /// Process-lifetime cache of resolved outlines, keyed by quest id + course
  /// room (a course-member read can carry private activities a plain read
  /// doesn't, so the two must not share a cache row) + display language
  /// (activity-card text follows the "app in target language" toggle, #8577,
  /// so a flip must miss the old row rather than replay the other language —
  /// the same key-by-l1 rule as `ActivityPlanFetchRequest.storageKey`).
  /// In-memory (not
  /// GetStorage) because [QuestOutline] carries session-scoped media CDN URLs —
  /// same reasoning as `ActivityPlanRepo`'s in-memory resolve cache.
  ///
  /// Holds successes and confirmed 404s. Caching a TRANSIENT error would pin
  /// it for the process lifetime, so every retry — the world map's empty-cache
  /// self-heal, a panel reopen — would replay the stale error instead of ever
  /// recovering (#8083); those stay uncached.
  ///
  /// A [MissingQuestException] is the exception, on the same reasoning as
  /// `ActivityPlanRepo._confirmedRemoved`: the CMS has *stated* the quest is
  /// gone, which is a fact about the resource rather than a failure to reach
  /// it, and old course rooms keep referencing removed quests indefinitely — so
  /// an uncached 404 is re-requested for the life of the process (~1,973 events
  /// / 24 users in 10 days, CLIENT-DWK, #8358). Recovery is not lost: a
  /// [forceRefresh] read bypasses the memo and a success replaces it, and the
  /// cache is process-scoped, so a restarted app re-checks a restored quest.
  static final Map<String, Result<QuestOutline>> _outlineCache = {};
  static final Map<String, Future<Result<QuestOutline>>> _outlineInflight = {};

  /// When each [_outlineCache] row was read, on [RateLimitPause.now].
  static final Map<String, DateTime> _outlineReadAt = {};

  /// The app start asks for every joined course's outline together, and each
  /// costs the server about 14 reads of its own: 41 at once made choreo answer
  /// 503 (#9864).
  static ConcurrentReadLimit _outlineReads = _newOutlineReads();

  static ConcurrentReadLimit _newOutlineReads() => ConcurrentReadLimit(
    maxRunning: maxOutlineReads,
    maxHold: listingReadTimeout,
  );

  /// The most outlines read at once.
  @visibleForTesting
  static const int maxOutlineReads = 4;

  /// How long a listing read waits for its answer before it fails, so a
  /// course page shows its error and Try again rather than loading forever.
  /// Choreo answered November's in-course reads in 1.1 s at the median, and
  /// never took longer than 15 s (#9864). Tests shorten it.
  @visibleForTesting
  static Duration listingReadTimeout = const Duration(seconds: 20);

  /// Test seam for [outline]: replaces [_buildOutline] when set, so the
  /// cache-on-success / never-cache-errors contract is testable without the
  /// networked read layer.
  @visibleForTesting
  static Future<Result<QuestOutline>> Function(
    String questId, {
    String? courseRoomId,
  })?
  debugBuildOutline;

  @visibleForTesting
  static void resetOutlineCacheForTest() {
    _outlineCache.clear();
    _outlineInflight.clear();
    _outlineReadAt.clear();
    _outlineReads = _newOutlineReads();
  }

  /// The full outline: quest + objective groups (LOs in order, each with its
  /// matching activities). Successes and confirmed 404s are cached per (quest
  /// id, course room, display language); transient errors are returned but
  /// never cached (see
  /// [_outlineCache]). Concurrent
  /// calls for the same key share one in-flight read. At most
  /// [maxOutlineReads] run at once, the last one asked for first.
  /// [courseRoomId] admits
  /// the quest owner's private activities when the caller is a joined member
  /// of that course. Pass [forceRefresh] to bypass the cache.
  ///
  /// [courseLoIds] is every Can-Do the course's record names (its Can-Dos and
  /// its removed ones): those the quest does not carry are asked for as
  /// `extra_lo_ids`, so a Can-Do a teacher added still lists its activities.
  /// [copyRevision] is the record's revision: a publish changes which copies
  /// exist, so it is part of the cache key (0 = no record, today's key).
  ///
  /// [activityIds] ([CourseListRules.activityIds]) is every activity the
  /// course's list names, asked for so the listing lists them all: a joined
  /// course and a preview alike (see [_questOutlineBody]). It and
  /// [courseLoIds] are part of the cache key, since two courses on one quest
  /// list different activities and Can-Dos.
  static Future<Result<QuestOutline>> outline(
    String questId, {
    String? courseRoomId,
    bool forceRefresh = false,
    Set<String> courseLoIds = const {},
    int copyRevision = 0,
    Set<String> activityIds = const {},
  }) async {
    // Read once: a queued read must ask in the language it is cached under.
    final l1 = displayL1;
    final cacheKey = _outlineCacheKey(
      questId,
      l1: l1,
      courseRoomId: courseRoomId,
      courseLoIds: courseLoIds,
      copyRevision: copyRevision,
      activityIds: activityIds,
    );
    if (!forceRefresh) {
      final cached = _outlineCache[cacheKey];
      if (cached != null) return Future.value(cached);
      final inflight = _outlineInflight[cacheKey];
      if (inflight != null) {
        _outlineReads.moveToFront(cacheKey);
        return inflight;
      }
    }

    return _readOutline(
      questId,
      cacheKey: cacheKey,
      l1: l1,
      courseRoomId: courseRoomId,
      forceRefresh: forceRefresh,
      courseLoIds: courseLoIds,
      activityIds: activityIds,
    );
  }

  /// [outline] asked of the server again although it is in the memo, for the
  /// translations that have arrived since, and the memo row replaced by the
  /// answer. A failed read leaves the row as it was.
  ///
  /// The course page and its map each repeat the same read, so an answer the
  /// other got within [_sharedRereadAge] serves both, as does one in flight.
  /// The quest row is not read again: no translation changes it.
  static Future<Result<QuestOutline>> rereadOutline(
    String questId, {
    String? courseRoomId,
    Set<String> courseLoIds = const {},
    int copyRevision = 0,
    Set<String> activityIds = const {},
  }) async {
    final l1 = displayL1;
    final cacheKey = _outlineCacheKey(
      questId,
      l1: l1,
      courseRoomId: courseRoomId,
      courseLoIds: courseLoIds,
      copyRevision: copyRevision,
      activityIds: activityIds,
    );
    final inflight = _outlineInflight[cacheKey];
    if (inflight != null) return inflight;
    final cached = _outlineCache[cacheKey];
    final readAt = _outlineReadAt[cacheKey];
    if (cached != null &&
        readAt != null &&
        RateLimitPause.now().difference(readAt) < _sharedRereadAge) {
      return cached;
    }
    return _readOutline(
      questId,
      cacheKey: cacheKey,
      l1: l1,
      courseRoomId: courseRoomId,
      courseLoIds: courseLoIds,
      activityIds: activityIds,
      knownQuest: cached?.asValue?.value.quest,
    );
  }

  /// Just under one interval, so a page's own last answer is never what its
  /// next re-read gets.
  static final Duration _sharedRereadAge =
      PendingTranslationReread.interval - const Duration(seconds: 1);

  /// Reads the outline from the server and seats it in the memo.
  static Future<Result<QuestOutline>> _readOutline(
    String questId, {
    required String cacheKey,
    required String l1,
    String? courseRoomId,
    bool forceRefresh = false,
    Set<String> courseLoIds = const {},
    Set<String> activityIds = const {},
    QuestPlan? knownQuest,
  }) async {
    final future = _outlineReads.run(
      cacheKey,
      () => debugBuildOutline != null
          ? debugBuildOutline!(questId, courseRoomId: courseRoomId)
          // forceRefresh travels down to [quest] so an explicit refresh also
          // bypasses the persisted removed verdict, not just this memo.
          : _buildOutline(
              questId,
              l1: l1,
              courseRoomId: courseRoomId,
              forceRefresh: forceRefresh,
              courseLoIds: courseLoIds,
              activityIds: activityIds,
              knownQuest: knownQuest,
            ),
    );
    _outlineInflight[cacheKey] = future;

    final outline = await future;

    if (outline.isValue || outline.error is MissingQuestException) {
      _outlineCache[cacheKey] = outline;
      _outlineReadAt[cacheKey] = RateLimitPause.now();
    }
    _outlineInflight.remove(cacheKey);

    return outline;
  }

  /// What [outline] would answer from its memo for the same arguments, now;
  /// null when it would have to read. [outline] answers a memo hit a
  /// microtask late, which is a frame late for a widget that mounts over a
  /// course another widget just read (#10221).
  static Result<QuestOutline>? cachedOutline(
    String questId, {
    String? courseRoomId,
    Set<String> courseLoIds = const {},
    int copyRevision = 0,
    Set<String> activityIds = const {},
  }) =>
      _outlineCache[_outlineCacheKey(
        questId,
        l1: displayL1,
        courseRoomId: courseRoomId,
        courseLoIds: courseLoIds,
        copyRevision: copyRevision,
        activityIds: activityIds,
      )];

  /// The memo row of an [outline] read: everything the read asks with.
  static String _outlineCacheKey(
    String questId, {
    required String l1,
    required String? courseRoomId,
    required Set<String> courseLoIds,
    required int copyRevision,
    required Set<String> activityIds,
  }) =>
      '$questId|${courseRoomId ?? ''}|$l1'
      '${copyRevision > 0 ? '|r$copyRevision' : ''}'
      '${activityIds.isEmpty ? '' : '|${_sortedIds(activityIds)}'}'
      '${courseLoIds.isEmpty ? '' : '|lo:${_sortedIds(courseLoIds)}'}';

  static String _sortedIds(Set<String> ids) => (ids.toList()..sort()).join(',');

  /// Build a fresh outline — two reads (the quest, then the choreo outline read
  /// for its Missions and activities). Uncached; callers use [outline].
  /// [knownQuest] stands in for the first read.
  static Future<Result<QuestOutline>> _buildOutline(
    String questId, {
    required String l1,
    String? courseRoomId,
    bool forceRefresh = false,
    Set<String> courseLoIds = const {},
    Set<String> activityIds = const {},
    QuestPlan? knownQuest,
  }) async {
    try {
      final result = knownQuest != null
          ? Result.value(knownQuest)
          : await QuestRepo.quest(questId, forceRefresh: forceRefresh);
      final quest = result.result;
      if (quest == null) {
        return Result.error(result.error ?? MissingQuestException());
      }

      final outlineResult = await _questOutlineRead(
        questId,
        l1: l1,
        courseRoomId: courseRoomId,
        extraLoIds: extraLoIdsFor(courseLoIds, quest.learningObjectiveIds),
        activityIds: activityIds,
      );
      final read = outlineResult.result;
      if (read == null) {
        return Result.error(
          outlineResult.error ?? "Failed to fetch activities",
        );
      }

      final byLo = <String, List<QuestActivity>>{};
      for (final a in read.activities) {
        final qa = QuestActivity(activityId: a.plan.activityId, plan: a.plan);
        for (final ref in a.refs) {
          (byLo[ref] ??= []).add(qa);
        }
      }

      // Step order is the quest row's; the text is the outline read's. A
      // Mission the server left out keeps the bare step (id, no text) so the
      // group still exists and its activities still count. The plan's note
      // shows until a course's own copy replaces it ([forRules]).
      final groups = quest.sequence
          .map(
            (step) => QuestObjectiveGroup(
              objective: read.missions[step.objective.id] ?? step.objective,
              activities: byLo[step.objective.id] ?? const [],
              pacing: step.note == null ? null : MissionPacing(note: step.note),
            ),
          )
          .toList();

      // Can-Dos the listing returned beyond the quest's own (ones the course
      // record added), in the listing's order.
      final questLoIds = quest.learningObjectiveIds.toSet();
      final addedGroups = [
        for (final mission in read.missions.values)
          if (!questLoIds.contains(mission.id))
            QuestObjectiveGroup(
              objective: mission,
              activities: byLo[mission.id] ?? const [],
            ),
      ];

      return Result.value(
        QuestOutline(
          quest: quest,
          groups: groups,
          addedGroups: addedGroups,
          listedCards: read.cards,
          familyIdsByActivity: {
            for (final a in read.activities)
              if (a.familyIds.isNotEmpty) a.plan.activityId: a.familyIds,
          },
        ),
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"quest_id": questId},
        level: PangeaHttpException.severityOf(e),
      );
      return Result.error(e);
    }
  }
}
