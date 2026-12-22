import 'dart:math';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/session_xp_room_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/quests/session_xp.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// One value per activity from its sessions' [(activityId, stars)] pairs: the
/// best session's. The per-member reduction every stars reader applies before
/// crediting a family (activity_family.dart).
Map<String, int> bestStarsByActivity(
  Iterable<({String activityId, int stars})> sessions,
) {
  final best = <String, int>{};
  for (final session in sessions) {
    best[session.activityId] = max(
      best[session.activityId] ?? 0,
      session.stars,
    );
  }
  return best;
}

/// One value per activity from its sessions' [(activityId, xp)] pairs:
/// every session with XP summed (XP is effort, so repeats accumulate). The per-member
/// reduction the XP readers apply before crediting a family
/// (activity_family.dart).
Map<String, int> sumXpByActivity(
  Iterable<({String activityId, int xp})> sessions,
) {
  final xp = <String, int>{};
  for (final session in sessions) {
    // A session that earned nothing leaves no entry.
    if (session.xp <= 0) continue;
    xp[session.activityId] = (xp[session.activityId] ?? 0) + session.xp;
  }
  return xp;
}

extension QuestsClientExtension on Client {
  /// The learner's goal checkmarks per activity: their best single session's
  /// orchestrator-awarded goals. What the map's ranking reserves trail slots
  /// for; cards and Missions read XP ([userXpByActivity]).
  /// Raw per member: readers that answer for a course credit it across the
  /// activity's copies ([CourseCredit], activity_family.dart).
  Map<String, int> get userStarsByActivity => bestStarsByActivity([
    for (final room in rooms)
      if (room.activityId != null)
        (activityId: room.activityId!, stars: room.ownCompletedGoals.length),
  ]);

  /// The learner's saved sessions per activity, in their current language
  /// ([CourseLanguageScope.savedSessionInTargetLanguage]): what a "finished"
  /// activity's stamp ([finishedActivityIds]) and the Mission page's Finished
  /// row list (#9559).
  Map<String, List<Room>> get savedSessionsByActivity {
    final inLanguage = CourseLanguageScope.savedSessionIdsInTargetLanguage(
      this,
    );
    final sessions = <String, List<Room>>{};
    for (final room in rooms) {
      final activityId = room.activityId;
      if (activityId == null ||
          !room.hasArchivedActivity ||
          !CourseLanguageScope.savedSessionInTargetLanguage(room, inLanguage)) {
        continue;
      }
      (sessions[activityId] ??= []).add(room);
    }
    return sessions;
  }

  /// The learner's sessions per activity whose XP counts, in their current
  /// language: every session they hold a seat in, saved or still running, so
  /// a Mission fills as its XP is earned and leaving a session's room takes
  /// it off (quests.instructions.md, "What fills a Can-Do"). A saved session
  /// counts as in [savedSessionsByActivity]; one still running by its
  /// activity's language ([CourseLanguageScope.sessionInTargetLanguage]).
  /// Every activity XP figure counts these.
  Map<String, List<Room>> get countedSessionsByActivity {
    final inLanguage = CourseLanguageScope.savedSessionIdsInTargetLanguage(
      this,
    );
    final sessions = <String, List<Room>>{};
    for (final room in rooms) {
      final activityId = room.activityId;
      if (activityId == null || !room.hasPickedRole) continue;
      final inScope = room.hasArchivedActivity
          ? CourseLanguageScope.savedSessionInTargetLanguage(room, inLanguage)
          : CourseLanguageScope.sessionInTargetLanguage(room);
      if (inScope) (sessions[activityId] ??= []).add(room);
    }
    return sessions;
  }

  /// The activities the learner has finished: XP from a saved session of
  /// them in their current language, the one rule every completed stamp
  /// reads (#9559). A session still running adds to its activity's XP and
  /// its Missions, and finishes nothing until it is saved.
  Set<String> get finishedActivityIds => userXpByActivity(
    MissionXpCache.instance.creditedXpByRoom,
    sessions: sessionXpOf(savedSessionsByActivity),
  ).keys.toSet();

  /// The activities of the learner's sessions whose plan hasn't loaded, or
  /// expired from the cache and is reloading. Until it lands, the session's
  /// goals count no XP ([sessionXp] reads them from the plan), and a saved
  /// one not filed under a language counts none at all
  /// ([CourseLanguageScope.savedSessionInTargetLanguage]).
  Set<String> get countedSessionActivitiesAwaitingPlan => {
    for (final room in rooms)
      if (room.hasPickedRole && room.activityPlan == null) ?room.activityId,
  };

  /// The activities of the learner's sessions whose plan is on its way
  /// ([ActivityRoomExtension.activityPlanLoading]). Unlike
  /// [countedSessionActivitiesAwaitingPlan], a plan whose read failed or
  /// whose activity was removed is not listed, so a surface that shows a
  /// loading state until these land can't show it for good.
  Set<String> get countedSessionActivitiesLoadingPlan => {
    for (final room in rooms)
      if (room.hasPickedRole && room.activityPlanLoading) ?room.activityId,
  };

  /// The learner's activity XP per activity: every session of it whose XP
  /// counts ([countedSessionsByActivity]), each counting the XP credited to
  /// its room ([creditedXpByRoom] — the chat XP earned there plus practice
  /// credited to it, MissionXpCache) and what the goals the learner was
  /// awarded in it pay ([SessionXpRoomExtension.goalXpOf]). Repeat sessions
  /// accumulate — XP is effort — and a session counts as its XP is earned,
  /// saved or not
  /// (quests.instructions.md, "What fills a Can-Do").
  ///
  /// Raw per member: readers that answer for a course credit it across the
  /// activity's copies ([CourseCredit.creditedBy]). Pass [sessions]
  /// ([sessionXpOf]) when comparing with another figure over the same
  /// sessions.
  Map<String, int> userXpByActivity(
    Map<String, int> creditedXpByRoom, {
    List<SessionXp>? sessions,
  }) => sumXpByActivity([
    for (final session in sessions ?? sessionXpOf(countedSessionsByActivity))
      (
        activityId: session.activityId,
        xp: (creditedXpByRoom[session.roomId] ?? 0) + session.goalXp,
      ),
  ]);

  /// Each of [sessionsByActivity] ([countedSessionsByActivity]) with its goal
  /// XP, when that was awarded and the Can-Do it saved: what
  /// [userXpByActivity], [userXpBreakdownByActivity] and [canDoTotals] count.
  /// Goals are read from the session's plan, which can leave the cache between
  /// two reads, so figures that must agree are built from one list (#10114).
  List<SessionXp> sessionXpOf(Map<String, List<Room>> sessionsByActivity) => [
    for (final entry in sessionsByActivity.entries)
      for (final room in entry.value)
        SessionXp(
          activityId: entry.key,
          roomId: room.id,
          goalXp: _ownGoalXp(room),
          goalsAt: room.orchestratorAwardedGoalsAt,
          hasSavedCanDo: room.hasSavedCanDo,
          savedCanDoId: room.savedCanDoId,
        ),
  ];

  /// [userXpByActivity] split by source: the same sessions, with each room's
  /// chat, speaking and practice XP kept apart and the goal checkmarks on
  /// their own. Pass [sessions] as for [userXpByActivity].
  Map<String, MissionXpBreakdown> userXpBreakdownByActivity({
    required Map<String, int> chatXpByRoom,
    required Map<String, int> practiceXpByRoom,
    Map<String, int> speakingXpByRoom = const {},
    List<SessionXp>? sessions,
  }) {
    final xp = <String, MissionXpBreakdown>{};
    for (final session in sessions ?? sessionXpOf(countedSessionsByActivity)) {
      xp[session.activityId] =
          (xp[session.activityId] ?? MissionXpBreakdown.zero) +
          MissionXpBreakdown(
            chat: chatXpByRoom[session.roomId] ?? 0,
            speaking: speakingXpByRoom[session.roomId] ?? 0,
            goals: session.goalXp,
            practice: practiceXpByRoom[session.roomId] ?? 0,
          );
    }
    return xp..removeWhere((_, sum) => sum.total <= 0);
  }

  /// [userXpBreakdownByActivity] read from the shared [MissionXpCache].
  Map<String, MissionXpBreakdown> get cachedXpBreakdownByActivity {
    final cache = MissionXpCache.instance;
    return userXpBreakdownByActivity(
      chatXpByRoom: cache.chatXpByRoom,
      practiceXpByRoom: cache.practiceXpByRoom,
      speakingXpByRoom: cache.speakingXpByRoom,
    );
  }

  /// The learner's one total on each Can-Do, over [courses], their joined ones
  /// in the current language: every counted session and all their practice,
  /// read from the shared [MissionXpCache].
  CanDoTotals canDoTotals(Iterable<CourseLoOutline> courses) {
    final cache = MissionXpCache.instance;
    return CanDoTotals.of(
      sessions: sessionXpOf(countedSessionsByActivity),
      courses: courses,
      merges: CanDoMergesRepo.merges.value,
      chatXpByRoom: cache.chatXpByRoom,
      speakingXpByRoom: cache.speakingXpByRoom,
      practiceXpByRoom: cache.practiceXpByRoom,
      practiceXpByLemma: cache.practiceXpByLemma,
    );
  }

  /// The shared resolution over [joined], the learner's joined courses, and
  /// [viewed], courses the world map shows that they have not joined, which
  /// credit nothing. A course in another language is left out: no progress at
  /// all rather than its goals without its XP (#9559).
  ///
  /// Callers keep their outlines between syncs, so each joined course's XP
  /// number is read from its room here: one a teacher changes reaches an open
  /// app without a reload (#10260).
  ProgressionResolution progressionOver(
    Iterable<CourseLoOutline> joined, {
    Iterable<CourseLoOutline> viewed = const [],
  }) {
    bool inScope(CourseLoOutline outline) =>
        CourseLanguageScope.courseInTargetLanguage(
          getRoomById(outline.courseId),
        );
    final courses = [
      for (final outline in joined.where(inScope))
        switch (getRoomById(outline.courseId)) {
          final course? => outline.withXpToComplete(course.xpToCompleteMission),
          null => outline,
        },
    ];
    final totals = canDoTotals(courses);
    return resolveProgression(
      outlines: [...courses, ...viewed.where(inScope)],
      totals: totals,
      stars: MissionXpCache.instance.starsOver(totals),
    );
  }

  /// [outline]'s Missions for the course's progress record (client#9643): each
  /// one's total and its parts as the app shows them, and whether it is
  /// complete at the number the course asks for. [outline] is [course]'s own.
  /// A Mission the course shows no activity for is included, though the course
  /// page leaves it out. Read in one go with [totals] and [stars], so the parts
  /// add up.
  Map<String, CanDoProgress> canDoProgress(
    CourseLoOutline outline, {
    required Room course,
    required CanDoTotals totals,
    required CanDoStars stars,
  }) {
    final cache = MissionXpCache.instance;
    final courseRoomIds = course.spaceChildIds;
    CanDoProgress entryOf(String canDoId) {
      final breakdown = totals.xpOf(canDoId);
      final bestXp = max(stars.bestXpOf(canDoId), breakdown.total);
      return CanDoProgress(
        xp: breakdown.total,
        breakdown: breakdown,
        bestXp: bestXp,
        elsewhereXp: totals.elsewhereXpOf(
          canDoId,
          course: outline,
          courseRoomIds: courseRoomIds,
        ),
        completed: bestXp >= outline.xpToComplete,
        skills: CanDoProgress.skillsOf(
          totals.splitOf(
            canDoId,
            byRoom: cache.skillXpByRoom,
            byLemma: cache.skillXpByLemma,
          ),
        ),
        practiceByUse: CanDoProgress.practiceByUseOf(
          totals.splitOf(
            canDoId,
            byRoom: cache.practiceXpByUseByRoom,
            byLemma: cache.practiceXpByUseByLemma,
          ),
        ),
        speakingByUse: CanDoProgress.speakingByUseOf(
          totals.splitOf(canDoId, byRoom: cache.speakingXpByUseByRoom),
        ),
      );
    }

    return {
      for (final canDoId in outline.activityIdsByLo.keys)
        canDoId: entryOf(canDoId),
    };
  }

  /// [missionId]'s group in the first joined course in the learner's current
  /// language that carries it, as that course shows it (its own list). Null
  /// when none does — a stale link, a course since left, or a
  /// Mission only another language's course holds.
  Future<QuestObjectiveGroup?> joinedMissionGroup(String missionId) async {
    // Only courses in the learner's current language: the same Mission can
    // sit in a course of another language, whose word list would match none
    // of this language's words (#9559).
    for (final room in joinedCourseRooms.where(
      CourseLanguageScope.courseInTargetLanguage,
    )) {
      final questId = room.coursePlan?.uuid;
      if (questId == null) continue;
      // Read as the course page reads it, so the two share one read and a
      // Can-Do the teacher added is found.
      final rules = room.courseListRules;
      final outline = (await QuestRepo.outline(
        questId,
        courseRoomId: room.id,
        courseLoIds: rules.missions?.allLoIds ?? const {},
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      )).result;
      // silent-ok: a course whose outline fails is reported where it loads
      // (reportCourseOutlineFailure); the next joined course may carry it.
      if (outline == null) continue;
      for (final group in outline.forCourse(room).groups) {
        if (group.objective.id == missionId) return group;
      }
    }
    return null;
  }

  /// One session's XP: the XP credited to its room plus its goal checkmarks.
  /// What [userXpByActivity] counts for it, and what the goal header's
  /// number shows while it runs.
  int sessionXp(Room room, Map<String, int> creditedXpByRoom) =>
      (creditedXpByRoom[room.id] ?? 0) + _ownGoalXp(room);

  /// The learner's own goal XP in [room]: what their goals there pay
  /// ([SessionXpRoomExtension.goalXpOf]) or what was recorded as they met them
  /// (`GoalRecord`), whichever is higher, so a goal once paid stays paid.
  int _ownGoalXp(Room room) {
    final userId = userID;
    if (userId == null) return 0;
    final goalXp = room.goalXpOf(userId);
    if (!room.hasSavedGoalXp) return goalXp;
    return max(goalXp, MissionXpCache.instance.goalXpByRoom[room.id] ?? 0);
  }
}
