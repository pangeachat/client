import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/mission_due_date.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// One Mission (Can-Do) in a course's own copy: which Learning Objective, the
/// activity content ids that satisfy it in this course, and the teacher's
/// optional note and soft due date.
class CourseMission {
  final String loId;
  final List<String> activityIds;

  /// Activities the teacher hid or removed in this Can-Do: not shown to
  /// students, still credited to the Can-Do. Showing one again moves it back
  /// to [activityIds].
  final List<String> removedActivityIds;
  final String? note;

  /// A UTC instant. Shown, never enforced: nothing is blocked after it.
  final DateTime? dueAt;

  const CourseMission({
    required this.loId,
    required this.activityIds,
    this.removedActivityIds = const [],
    this.note,
    this.dueAt,
  });

  Map<String, dynamic> toJson() => {
    'lo_id': loId,
    'activity_ids': activityIds,
    if (removedActivityIds.isNotEmpty)
      'removed_activity_ids': removedActivityIds,
    if (note != null) 'note': note,
    if (dueAt != null) 'due_at': dueAt!.toUtc().toIso8601String(),
  };
}

/// A Can-Do the teacher removed: not shown, but its activities stay credited
/// to the course total. [activityIds] holds every credited id of the Can-Do at
/// removal (its shown ids, then its hidden ones); the first [shownCount] were
/// shown, so restoring it puts those back and keeps the rest hidden.
class RemovedMission {
  final String loId;
  final List<String> activityIds;
  final int shownCount;

  const RemovedMission({
    required this.loId,
    required this.activityIds,
    required this.shownCount,
  });

  Map<String, dynamic> toJson() => {
    'lo_id': loId,
    'activity_ids': activityIds,
    'shown_count': shownCount,
  };
}

/// The `pangea.course_missions` course-space state event: the course's own
/// frozen copy of its Can-Do list (content-studio.instructions.md). The course
/// reads only this list; a course with none it can read shows no Can-Dos
/// ([CourseListRules]).
class CourseMissionsEvent {
  static const int schemaVersion = 1;
  static const int maxNoteLength = 280;
  static final RegExp _hasUtcOffset = RegExp(r'T.*(Z|[+-]\d{2}:?\d{2})$');

  final int revision;
  final String? timeZone;

  /// The course's first day ("YYYY-MM-DD" in [timeZone]), where its first
  /// Can-Do starts. Read only; null when the record has none.
  final String? startDate;
  final List<CourseMission> missions;

  /// Can-Dos the teacher removed; empty on every v1 record. Readers that
  /// predate it ignore the field.
  final List<RemovedMission> removedMissions;

  const CourseMissionsEvent({
    required this.revision,
    required this.missions,
    this.removedMissions = const [],
    this.timeZone,
    this.startDate,
  });

  /// Every Can-Do the record names: the shown ones and the removed ones.
  Set<String> get allLoIds => {
    for (final m in missions) m.loId,
    for (final m in removedMissions) m.loId,
  };

  Map<String, dynamic> toJson() => {
    'version': schemaVersion,
    'revision': revision,
    if (timeZone != null) 'time_zone': timeZone,
    'missions': [for (final m in missions) m.toJson()],
    if (removedMissions.isNotEmpty)
      'removed_missions': [for (final m in removedMissions) m.toJson()],
  };

  /// Strict parse: any field of the wrong type, a version other than 1, a
  /// revision below 1, a duplicate Can-Do, an over-long note or an unreadable
  /// due date makes the whole record invalid (null), so a malformed copy can
  /// never half-apply.
  static CourseMissionsEvent? tryParse(Object? content) {
    if (content is! Map) return null;
    if (content['version'] != schemaVersion) return null;
    final revision = content['revision'];
    if (revision is! int || revision < 1) return null;
    final timeZone = content['time_zone'];
    if (timeZone != null && (timeZone is! String || timeZone.isEmpty)) {
      return null;
    }
    final rawMissions = content['missions'];
    if (rawMissions is! List) return null;

    final missions = <CourseMission>[];
    final seen = <String>{};
    for (final raw in rawMissions) {
      if (raw is! Map) return null;
      final loId = raw['lo_id'];
      if (loId is! String || loId.isEmpty || !seen.add(loId)) return null;
      final rawIds = raw['activity_ids'];
      if (rawIds is! List || rawIds.any((id) => id is! String)) return null;
      final rawRemoved = raw['removed_activity_ids'];
      if (rawRemoved != null &&
          (rawRemoved is! List || rawRemoved.any((id) => id is! String))) {
        return null;
      }
      final note = raw['note'];
      if (note != null && (note is! String || note.length > maxNoteLength)) {
        return null;
      }
      final rawDue = raw['due_at'];
      DateTime? dueAt;
      if (rawDue != null) {
        // An instant: a bare local time or date would read in the viewer's
        // zone, so the offset (or Z) is required.
        if (rawDue is! String || !_hasUtcOffset.hasMatch(rawDue)) return null;
        dueAt = DateTime.tryParse(rawDue)?.toUtc();
        if (dueAt == null) return null;
      }
      missions.add(
        CourseMission(
          loId: loId,
          activityIds: rawIds.cast<String>().toSet().toList(),
          removedActivityIds: rawRemoved == null
              ? const []
              : (rawRemoved as List).cast<String>().toSet().toList(),
          note: note as String?,
          dueAt: dueAt,
        ),
      );
    }
    final removedMissions = <RemovedMission>[];
    final rawRemovedMissions = content['removed_missions'];
    if (rawRemovedMissions != null) {
      if (rawRemovedMissions is! List) return null;
      for (final raw in rawRemovedMissions) {
        if (raw is! Map) return null;
        final loId = raw['lo_id'];
        final ids = raw['activity_ids'];
        final shownCount = raw['shown_count'];
        if (loId is! String ||
            loId.isEmpty ||
            ids is! List ||
            ids.any((id) => id is! String) ||
            shownCount is! int ||
            shownCount < 0 ||
            shownCount > ids.length) {
          return null;
        }
        removedMissions.add(
          RemovedMission(
            loId: loId,
            activityIds: ids.cast<String>().toList(),
            shownCount: shownCount,
          ),
        );
      }
    }
    return CourseMissionsEvent(
      revision: revision,
      timeZone: timeZone as String?,
      startDate: switch (content['start_date']) {
        final String day when RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) =>
          day,
        _ => null,
      },
      missions: missions,
      removedMissions: removedMissions,
    );
  }

  /// The copy a new course starts with: every Can-Do of [outline] in order,
  /// each with the listed activities its [pins] name, else its quest entry's
  /// selection ([chosenActivityIds]), and the plan's note. A Can-Do with
  /// neither starts empty and shows the short list
  /// [missionShownActivityIds] picks on each read, which is ranked once choreo
  /// ranks a member's read of its own course. Copying the whole listing froze
  /// dozens of activities at any level into it (#9864). A note longer than
  /// [maxNoteLength] is left out, since it would make readers refuse the
  /// whole copy ([longNoteLoIds]). No time zone (dates show in the viewer's
  /// zone until the Studio's first publish sets one).
  static CourseMissionsEvent snapshotOf(
    QuestOutline outline, {
    Map<String, List<String>>? pins,
    int revision = 1,
  }) => CourseMissionsEvent(
    revision: revision,
    missions: [
      for (final group in outline.groups)
        CourseMission(
          loId: group.objective.id,
          activityIds: [
            ...?chosenActivityIds(
              {for (final a in group.activities) a.activityId},
              pins?[group.objective.id],
              selected: outline.quest.activitySelections[group.objective.id],
            ),
          ],
          note: (group.pacing?.note?.length ?? 0) <= maxNoteLength
              ? group.pacing?.note
              : null,
        ),
    ],
  );

  /// The Can-Dos of [outline] whose note [snapshotOf] leaves out. The CMS
  /// refuses such a plan note, so any here is reported by the writer.
  static List<String> longNoteLoIds(QuestOutline outline) => [
    for (final group in outline.groups)
      if ((group.pacing?.note?.length ?? 0) > maxNoteLength) group.objective.id,
  ];

  /// The Mission ids this copy lists that [quest] still carries, in the
  /// copy's order — the effective Can-Do list for a reader that has only the
  /// quest, not the full outline.
  List<String> loIdsWithin(QuestPlan quest) {
    final questLoIds = quest.learningObjectiveIds.toSet();
    return [
      for (final m in missions)
        if (questLoIds.contains(m.loId)) m.loId,
    ];
  }
}

/// Why a course has no Can-Do list of its own that the app can read.
enum CourseListProblem {
  /// The course has no list at all: its creator's save never landed, or an
  /// older app emptied it, as Matrix clears state.
  missing,

  /// The course has a list the app cannot use: it is malformed.
  damaged,

  /// The course has a list in a format newer than this build reads
  /// ([CourseMissionsEvent.schemaVersion]): a valid list, shown once the app
  /// is updated.
  newerFormat,
}

/// What a course says about its own Can-Do list: its copy, or why there is
/// none it can read. A course never shows its quest in place of its own list
/// (content-lifecycle, "Course spaces"; client#9828), so a course with a
/// [problem] shows no Can-Dos at all.
class CourseListRules {
  final CourseMissionsEvent? missions;
  final CourseListProblem? problem;

  /// A course's readable list; null [missions] is [none].
  const CourseListRules({this.missions}) : problem = null;

  const CourseListRules.unreadable(CourseListProblem this.problem)
    : missions = null;

  /// No course: a quest on its own (the plan picker, a quest preview) shows
  /// the quest with the plan's selections.
  static const none = CourseListRules();

  /// A course's rules from its `pangea.course_missions` state [content]: null
  /// or empty when the course has none. Who sent it is not checked: a new
  /// course takes one only from an admin (`default_power_level.dart`), and it
  /// stays the course's list when they are no longer one (client#10313).
  factory CourseListRules.ofCourse(Object? content) {
    if (content == null || content is Map && content.isEmpty) {
      return const CourseListRules.unreadable(CourseListProblem.missing);
    }
    final missions = CourseMissionsEvent.tryParse(content);
    if (missions != null) return CourseListRules(missions: missions);
    final version = content is Map ? content['version'] : null;
    return CourseListRules.unreadable(
      version is int && version > CourseMissionsEvent.schemaVersion
          ? CourseListProblem.newerFormat
          : CourseListProblem.damaged,
    );
  }

  /// The copy's revision, 0 when there is none — what a refresh compares.
  int get revision => missions?.revision ?? 0;

  /// Every activity the course's list names, removed ones included because
  /// the course still credits them: what a read of its outline asks for, so
  /// the listing lists them all (#9864).
  Set<String> get activityIds => {
    if (missions case final copy?) ...[
      for (final m in copy.missions) ...[
        ...m.activityIds,
        ...m.removedActivityIds,
      ],
      for (final m in copy.removedMissions) ...m.activityIds,
    ],
  };
}

extension CourseMissionsRoomExtension on Room {
  /// The course's own copy, or null when absent or malformed.
  CourseMissionsEvent? get courseMissions => courseListRules.missions;

  /// This course's list, or why it has none it can read.
  CourseListRules get courseListRules => CourseListRules.ofCourse(
    getState(PangeaEventTypes.courseMissions)?.content,
  );
}

/// The activity ids a course's Can-Do shows, out of what the listing returns
/// for it ([available], in listing order): [mission]'s own ids that are
/// available, in its order. When none is — an empty selection, or every
/// selected activity since hidden or deleted — the Can-Do shows its quest
/// entry's activities instead, never nothing (content-lifecycle, "Course
/// spaces"; client#9988): the entry's [entrySelection] that is available,
/// else every available activity.
///
/// The fallback is the quest's, not the course's: it leaves out the course's
/// own activity copies while any library activity is left, and anything the
/// teacher removed from this Can-Do together with its family, since removing
/// is for good. [familyIdsByActivity] is the listing's `family_ids` (root
/// first).
///
/// Without an available entry selection the fallback is cut to [limit]
/// ([questEntryFallbackLimit]); null leaves it whole, which is what the
/// Can-Do credits, so a learner's sessions on an activity that drops out of
/// the shown few still count (Will, 2026-12-16: "count all, show 5").
List<String> missionShownActivityIds(
  CourseMission mission, {
  required List<String> available,
  required List<String>? entrySelection,
  required Map<String, List<String>> familyIdsByActivity,
  int? limit = questEntryFallbackLimit,
}) {
  final availableIds = available.toSet();
  final listed = [
    for (final id in mission.activityIds)
      if (availableIds.contains(id)) id,
  ];
  if (listed.isNotEmpty) return listed;

  List<String> familyOf(String id) => familyIdsByActivity[id] ?? [id];
  bool isCourseCopy(String id) => familyOf(id).first != id;
  final removed = {
    for (final id in mission.removedActivityIds) ...familyOf(id),
  };
  final notRemoved = [
    for (final id in available)
      if (!familyOf(id).any(removed.contains)) id,
  ];
  final library = [
    for (final id in notRemoved)
      if (!isCourseCopy(id)) id,
  ];
  // Course copies only when nothing else is left, so the Can-Do still shows
  // something. One with every activity removed shows none: the teacher's
  // removal wins.
  final candidates = library.isNotEmpty ? library : notRemoved;
  // In the entry's selection order when it wins, else the listing's, as for
  // a course with no list of its own ([QuestOutline.restrictedTo]).
  final shown = effectivePinnedActivityIds(
    candidates.toSet(),
    null,
    selected: entrySelection,
  ).toList();
  // The entry's own selection is shown whole, as the quest shows it. Without
  // one, the quest shows a short ranked list, so the fallback is cut to the
  // same length rather than every activity the listing returns for the
  // Can-Do. Choreo still answers a member's read of its own course newest
  // first, not ranked; it ranks that read once every reader sends its
  // course's ids (client#9864).
  final entryWins = entrySelection?.any(candidates.toSet().contains) ?? false;
  return entryWins || limit == null ? shown : shown.take(limit).toList();
}

/// The most activities a Can-Do shows when neither the course nor its quest
/// entry has any selected activity left: the quests doc's short ranked list,
/// at most about five. Mirrors choreo's `QUEST_ENTRY_LISTING_LIMIT`.
const questEntryFallbackLimit = 5;

extension QuestOutlineForCourse on QuestOutline {
  /// This outline as [room]'s course shows it — the one helper every reader of
  /// a course's Can-Dos goes through. Null [room] (previews, no joined course)
  /// is the shared quest with the plan's selections and notes.
  QuestOutline forCourse(Room? room) =>
      forRules(room?.courseListRules ?? CourseListRules.none);

  /// The pure transform behind [forCourse]. A PURE COPY: the outline cache is
  /// shared across courses built from one quest, so this never mutates it.
  ///
  /// With a copy: the copy's Can-Dos in its order (ones the quest no longer
  /// carries drop), each with the copy's activity ids that the library still
  /// returns (in the copy's order), else its quest entry's
  /// ([missionShownActivityIds]), plus the note and due date. The
  /// quest's sequence is reordered to match, so
  /// [QuestOutline.toCourseLoOutline]'s `orderedLoIds` follows the copy too.
  /// A Can-Do the copy lists that the quest does not carry (one a teacher
  /// added) comes from the listing's own Can-Dos ([addedGroups]).
  ///
  /// The listing also returns the course's own copies of activities; only the
  /// ids the copy lists are shown. Everything the copy credits — shown,
  /// hidden, and in removed Can-Dos — is gathered into [QuestOutline.credit]
  /// so progress follows an activity across its copies.
  /// A course with no list it can read ([CourseListRules.problem]) shows no
  /// Can-Dos, never the quest's. No course ([CourseListRules.none]): the
  /// plan's selections ([restrictedTo]).
  QuestOutline forRules(CourseListRules rules) {
    if (rules.problem != null) {
      return withCourse(
        quest: quest.withSequence(const []),
        groups: const [],
        credit: CourseCredit.none,
      );
    }
    final copy = rules.missions;
    if (copy == null) return restrictedTo(null);

    final groupsById = {
      for (final g in [...groups, ...addedGroups]) g.objective.id: g,
    };
    final selections = quest.activitySelections;
    final shownByLo = <String, List<String>>{};
    // A capped fallback's activities past the shown few: not shown, still
    // credited (see [missionShownActivityIds]).
    final unshownByLo = <String, List<String>>{};
    for (final mission in copy.missions) {
      final group = groupsById[mission.loId];
      if (group == null) continue;
      List<String> ids({int? limit}) => missionShownActivityIds(
        mission,
        available: [for (final a in group.activities) a.activityId],
        entrySelection: selections[mission.loId],
        familyIdsByActivity: familyIdsByActivity,
        limit: limit,
      );
      final shown = ids(limit: questEntryFallbackLimit);
      shownByLo[mission.loId] = shown;
      final unshown = [
        for (final id in ids())
          if (!shown.contains(id)) id,
      ];
      if (unshown.isNotEmpty) unshownByLo[mission.loId] = unshown;
    }
    final credit = _creditFor(copy, shownByLo, unshownByLo);
    final stepsById = {for (final s in quest.sequence) s.objective.id: s};
    final nextGroups = <QuestObjectiveGroup>[];
    final nextSteps = <QuestObjectiveStep>[];
    // Each Can-Do starts where the one before it ended, the first on the
    // course's start date.
    DateTime? previousEnd = courseStartInstant(copy.startDate, copy.timeZone);
    for (final mission in copy.missions) {
      final group = groupsById[mission.loId];
      if (group == null) continue;
      final startAt = previousEnd;
      previousEnd = mission.dueAt ?? previousEnd;
      // Shown in the record's order: a teacher can reorder a Can-Do's
      // activities (Content Studio v2). Records written before that listed
      // the library's order, so they read as they always did. An id the
      // listing no longer returns is dropped.
      final hidden = {
        ...mission.removedActivityIds,
        ...?unshownByLo[mission.loId],
      };
      final shownIds = shownByLo[mission.loId]!;
      final shownIdSet = shownIds.toSet();
      // Family members of what this Can-Do shows (an original the record
      // does not name) are credited here too, so their words count.
      final creditedHere = {
        for (final id in [
          ...mission.activityIds,
          ...shownIds,
          ...mission.removedActivityIds,
          ...?unshownByLo[mission.loId],
        ])
          credit.canonicalOf(id),
      };
      final available = {for (final a in group.activities) a.activityId: a};
      final shown = [for (final id in shownIds) available[id]!];
      final pacing = MissionPacing(
        note: mission.note,
        dueAt: mission.dueAt,
        startAt: mission.dueAt == null ? null : startAt,
        timeZone: copy.timeZone,
      );
      nextGroups.add(
        QuestObjectiveGroup(
          objective: group.objective,
          activities: shown,
          pacing: pacing.isEmpty ? null : pacing,
          credit: credit,
          hiddenActivities: [
            for (final a in group.activities)
              if (!shownIdSet.contains(a.activityId) &&
                  (hidden.contains(a.activityId) ||
                      (credit.family.containsKey(a.activityId) &&
                          creditedHere.contains(
                            credit.canonicalOf(a.activityId),
                          ))))
                a,
          ],
        ),
      );
      nextSteps.add(
        stepsById[mission.loId] ??
            QuestObjectiveStep(objective: group.objective, wasMinted: false),
      );
    }
    return withCourse(
      quest: quest.withSequence(nextSteps),
      groups: nextGroups,
      credit: credit,
    );
  }

  /// What [copy] credits: its activities in course order (each Can-Do's shown
  /// ids, then its hidden ones, then the removed Can-Dos'), grouped into
  /// families from the listing. [CourseCredit.none] when no activity has a
  /// copy and nothing is hidden or removed, so a course without copies reads
  /// exactly as it did before they existed.
  ///
  /// [shownByLo] is what each Can-Do the outline carries shows
  /// ([missionShownActivityIds]); a quest entry's activities shown in place
  /// of an empty selection are credited as shown, after the ids the copy
  /// names. [unshownByLo] is a capped fallback's rest: credited like a
  /// removed activity, unseen but counted.
  CourseCredit _creditFor(
    CourseMissionsEvent copy,
    Map<String, List<String>> shownByLo,
    Map<String, List<String>> unshownByLo,
  ) {
    ListedActivity listed(String id, {required bool shown}) => ListedActivity(
      activityId: id,
      familyIds: familyIdsByActivity[id] ?? const [],
      shown: shown,
    );
    final shownIdsByLo = {
      for (final m in copy.missions)
        m.loId: {...m.activityIds, ...?shownByLo[m.loId]},
    };
    final credited = <ListedActivity>[
      for (final m in copy.missions) ...[
        for (final id in shownIdsByLo[m.loId]!) listed(id, shown: true),
        for (final id in m.removedActivityIds) listed(id, shown: false),
        for (final id in unshownByLo[m.loId] ?? const <String>[])
          listed(id, shown: false),
      ],
      for (final rm in copy.removedMissions)
        for (final id in rm.activityIds) listed(id, shown: false),
    ];
    final hasHidden =
        copy.removedMissions.isNotEmpty ||
        unshownByLo.isNotEmpty ||
        copy.missions.any((m) => m.removedActivityIds.isNotEmpty);
    final hasFamily = credited.any(
      (a) => a.familyIds.any((id) => id != a.activityId),
    );
    if (!hasHidden && !hasFamily) return CourseCredit.none;
    return CourseCredit(
      family: activityFamily(credited),
      removedByLo: {
        for (final m in copy.missions)
          if (m.removedActivityIds.isNotEmpty ||
              unshownByLo.containsKey(m.loId))
            m.loId: [...m.removedActivityIds, ...?unshownByLo[m.loId]],
      },
      removedMissionActivityIds: {
        for (final rm in copy.removedMissions) ...rm.activityIds,
      },
      shownIds: {for (final ids in shownIdsByLo.values) ...ids},
    );
  }
}

/// The course-scoped map's marker filter: the cards [rules] lets this course
/// show. With a copy, a card stays when a listed Can-Do it satisfies shows it
/// ([missionShownActivityIds], so an empty selection falls back to the quest
/// entry's [selections] exactly as on the course page; [cards] must be the
/// whole listing, placed or not, for the two to agree). A course with no list
/// it can read shows no cards, never the quest's (client#9828). No course
/// ([CourseListRules.none]): the plan's [selections]
/// ([QuestPlan.activitySelections], [effectivePinnedActivityIds]), where only
/// the quest's Can-Dos ([listedLoIds]) decide, as on the quest's own page: a
/// card stays when one of them shows it, and a Can-Do the quest does not list
/// never lets an unselected card in (client#9839). With [listedLoIds] unknown
/// (the outline read failed), every Can-Do of a card counts.
List<QuestActivityCard> restrictCardsForCourse(
  List<QuestActivityCard> cards,
  CourseListRules rules, {
  Map<String, List<String>> selections = const {},
  Set<String>? listedLoIds,
}) {
  if (rules.problem != null) return const [];
  final copy = rules.missions;
  if (copy != null) {
    final availableByLo = <String, List<String>>{};
    for (final card in cards) {
      for (final loId in card.learningObjectiveRefs) {
        (availableByLo[loId] ??= []).add(card.activityId);
      }
    }
    final familyIdsByActivity = {
      for (final card in cards)
        if (card.familyIds.isNotEmpty) card.activityId: card.familyIds,
    };
    final allowedByLo = {
      for (final m in copy.missions)
        m.loId: missionShownActivityIds(
          m,
          available: availableByLo[m.loId] ?? const [],
          entrySelection: selections[m.loId],
          familyIdsByActivity: familyIdsByActivity,
        ).toSet(),
    };
    return cards
        .where(
          (card) => card.learningObjectiveRefs.any(
            (loId) => allowedByLo[loId]?.contains(card.activityId) ?? false,
          ),
        )
        .toList();
  }
  if (selections.isEmpty) return cards;
  bool counts(String loId) => listedLoIds?.contains(loId) ?? true;
  final availableByLo = <String, Set<String>>{};
  for (final card in cards) {
    for (final loId in card.learningObjectiveRefs.where(counts)) {
      (availableByLo[loId] ??= <String>{}).add(card.activityId);
    }
  }
  final allowedByLo = {
    for (final entry in availableByLo.entries)
      entry.key: effectivePinnedActivityIds(
        entry.value,
        null,
        selected: selections[entry.key],
      ),
  };
  return cards
      .where(
        (card) => card.learningObjectiveRefs
            .where(counts)
            .any((loId) => allowedByLo[loId]!.contains(card.activityId)),
      )
      .toList();
}
