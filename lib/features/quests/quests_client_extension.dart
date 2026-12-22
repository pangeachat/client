import 'dart:math';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/session_xp_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/quests/session_xp.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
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

  /// The goal XP of each of [sessionsByActivity]
  /// ([countedSessionsByActivity]) and when it was awarded: what
  /// [userXpByActivity], [userXpBreakdownByActivity] and
  /// `MissionCompletionReplay` count. Goals are read from the session's plan,
  /// which can leave the cache between two reads, so figures that must agree
  /// are built from one list (#10114).
  List<SessionXp> sessionXpOf(Map<String, List<Room>> sessionsByActivity) => [
    for (final entry in sessionsByActivity.entries)
      for (final room in entry.value)
        SessionXp(
          activityId: entry.key,
          roomId: room.id,
          goalXp: _ownGoalXp(room),
          goalsAt: room.orchestratorAwardedGoalsAt,
        ),
  ];

  /// [userXpByActivity] split by source: the same sessions, with each room's
  /// chat, speaking and practice XP kept apart and the goal checkmarks on
  /// their own. Feeds the Mission meters' split by source. Pass [sessions]
  /// as for [userXpByActivity].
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
  Map<String, MissionXpBreakdown> get cachedXpBreakdownByActivity =>
      cachedXpBreakdownOf(sessionXpOf(countedSessionsByActivity));

  /// [cachedXpBreakdownByActivity] over [sessions], read once by the caller.
  Map<String, MissionXpBreakdown> cachedXpBreakdownOf(
    List<SessionXp> sessions,
  ) {
    final cache = MissionXpCache.instance;
    return userXpBreakdownByActivity(
      sessions: sessions,
      chatXpByRoom: cache.chatXpByRoom,
      practiceXpByRoom: cache.practiceXpByRoom,
      speakingXpByRoom: cache.speakingXpByRoom,
    );
  }

  /// [group]'s XP by source: its activities' sessions plus practice outside
  /// any session on its words — what the resolver totals for it.
  /// Pass [byActivity] ([cachedXpBreakdownByActivity]) when breaking down
  /// several Missions at once, so the rooms are walked once.
  MissionXpBreakdown missionXpBreakdown(
    QuestObjectiveGroup group, {
    Map<String, MissionXpBreakdown>? byActivity,
  }) {
    final perActivity = byActivity ?? cachedXpBreakdownByActivity;
    var sum = MissionXpBreakdown(
      practice: MissionXpBreakdown.practiceFor(
        group.creditedLemmas,
        MissionXpCache.instance.practiceXpByLemma,
      ),
    );
    for (final id in _creditedActivityIds(group, perActivity.keys)) {
      sum = sum + (perActivity[id] ?? MissionXpBreakdown.zero);
    }
    return sum;
  }

  /// The activities out of [activityIds] whose XP counts toward [group]: its
  /// own, or with a course Can-Do list every member of an activity's family,
  /// which counts toward the member the course shows, hidden activities
  /// included (activity_family.dart).
  static Set<String> _creditedActivityIds(
    QuestObjectiveGroup group,
    Iterable<String> activityIds,
  ) {
    final credit = group.credit;
    if (credit.isEmpty) return {for (final a in group.activities) a.activityId};
    final ids = {
      for (final a in group.activities) credit.canonicalOf(a.activityId),
      for (final id
          in credit.removedByLo[group.objective.id] ?? const <String>[])
        credit.canonicalOf(id),
    };
    return {
      for (final id in activityIds)
        if (credit.family.containsKey(id) &&
            ids.contains(credit.canonicalOf(id)))
          id,
    };
  }

  /// [outline]'s Missions for the course's progress record (client#9643):
  /// each one's XP as its ring shows it, the split its meter shows, and
  /// whether it shows as complete. A Mission the course shows no activity for
  /// is included and never complete, since the course page gives it no star.
  /// [outline] is the course's own ([QuestOutlineForCourse.forCourse]);
  /// [xpByActivity] ([userXpByActivity]) and [byActivity]
  /// ([cachedXpBreakdownByActivity]) are passed so several courses walk the
  /// rooms once, both over one [sessionXpOf] list. [recorded] is the
  /// course's stored record entries, whose recorded completions stay
  /// complete. A caller that read [byActivity]
  /// before an await passes the [sessionsByActivity]
  /// ([countedSessionsByActivity]) and [practiceXpByUseByRoom]
  /// ([MissionXpCache.practiceXpByUseByRoom]) and [speakingXpByUseByRoom]
  /// ([MissionXpCache.speakingXpByUseByRoom]) read with it, so each entry's
  /// practice and speaking by use add up to its breakdown's figures.
  Map<String, CanDoProgress> canDoProgress(
    QuestOutline outline, {
    required int xpToComplete,
    required Map<String, int> xpByActivity,
    required Map<String, MissionXpBreakdown> byActivity,
    Map<String, CanDoProgress> recorded = const {},
    Map<String, List<Room>>? sessionsByActivity,
    Map<String, Map<ConstructUseTypeEnum, int>>? practiceXpByUseByRoom,
    Map<String, Map<ConstructUseTypeEnum, int>>? speakingXpByUseByRoom,
  }) {
    final courseOutline = outline.toCourseLoOutline(xpToComplete: xpToComplete);
    final rollup =
        resolveProgression(
          outlines: [courseOutline],
          xpByActivity: xpByActivity,
          practiceXpByLemma: MissionXpCache.instance.practiceXpByLemma,
          recordedByCourse: {courseOutline.courseId: recorded},
        ).quests.firstOrNull?.rollup ??
        const {};
    final sessions = sessionsByActivity ?? countedSessionsByActivity;
    return {
      for (final group in outline.groups)
        group.objective.id: _canDoProgress(
          group,
          rollup[group.objective.id],
          byActivity,
          sessions,
          practiceXpByUseByRoom,
          speakingXpByUseByRoom,
        ),
    };
  }

  CanDoProgress _canDoProgress(
    QuestObjectiveGroup group,
    MissionProgress? progress,
    Map<String, MissionXpBreakdown> byActivity,
    Map<String, List<Room>> sessionsByActivity,
    Map<String, Map<ConstructUseTypeEnum, int>>? practiceXpByUseByRoom,
    Map<String, Map<ConstructUseTypeEnum, int>>? speakingXpByUseByRoom,
  ) {
    final breakdown = missionXpBreakdown(group, byActivity: byActivity);
    // The split reads the resolver's inputs, so they only part on a bug; the
    // record keeps the ring's figure, which is what the learner sees.
    if (progress != null && progress.xp != breakdown.total) {
      ErrorHandler.logErrorOnce(
        key: 'mission-split-mismatch:${group.objective.id}',
        e: 'A Mission\'s ring and its split disagree',
        data: {
          'missionId': group.objective.id,
          'ringXp': progress.xp,
          'splitXp': breakdown.total,
        },
        level: SentryLevel.warning,
      );
    }
    return CanDoProgress(
      xp: progress?.xp ?? breakdown.total,
      breakdown: breakdown,
      completed: progress?.satisfied ?? false,
      skills: CanDoProgress.skillsOf(
        missionSkillXp(group, sessionsByActivity: sessionsByActivity),
      ),
      practiceByUse: CanDoProgress.practiceByUseOf(
        missionPracticeXpByUse(
          group,
          sessionsByActivity: sessionsByActivity,
          practiceXpByUseByRoom: practiceXpByUseByRoom,
        ),
      ),
      speakingByUse: CanDoProgress.speakingByUseOf(
        missionSpeakingXpByUse(
          group,
          sessionsByActivity: sessionsByActivity,
          speakingXpByUseByRoom: speakingXpByUseByRoom,
        ),
      ),
    );
  }

  /// [group]'s XP by the skill it exercised — writing, speaking, listening,
  /// reading — over the same inputs as [missionXpBreakdown]: its activities'
  /// sessions and practice outside any session on its words. Goals are no
  /// skill and are not in it (their XP is [MissionXpBreakdown.goals]).
  /// Listening counts listening exercises only: hearing a message read aloud
  /// earns no XP. Pass [sessionsByActivity] ([countedSessionsByActivity]) when
  /// reading several Missions at once, so the rooms are walked once.
  Map<LearningSkillsEnum, int> missionSkillXp(
    QuestObjectiveGroup group, {
    Map<String, List<Room>>? sessionsByActivity,
  }) {
    final cache = MissionXpCache.instance;
    final xp = <LearningSkillsEnum, int>{};
    final sessions = sessionsByActivity ?? countedSessionsByActivity;
    for (final activityId in _creditedActivityIds(group, sessions.keys)) {
      for (final room in sessions[activityId] ?? const <Room>[]) {
        _addSkills(xp, cache.skillXpByRoom[room.id]);
      }
    }
    for (final lemma in group.creditedLemmas) {
      _addSkills(xp, cache.skillXpByLemma[lemma]);
    }
    return xp;
  }

  /// [group]'s practice XP by construct use type, over the same inputs as
  /// [missionXpBreakdown]'s practice: the practice part of its activities'
  /// sessions and practice outside any session on its words, so it adds up
  /// to that figure. The teacher dashboard shows it by exercise type
  /// (admin-dash#434). Pass [sessionsByActivity] as for [missionSkillXp],
  /// and [practiceXpByUseByRoom] as for [canDoProgress].
  Map<ConstructUseTypeEnum, int> missionPracticeXpByUse(
    QuestObjectiveGroup group, {
    Map<String, List<Room>>? sessionsByActivity,
    Map<String, Map<ConstructUseTypeEnum, int>>? practiceXpByUseByRoom,
  }) {
    final cache = MissionXpCache.instance;
    final xp = <ConstructUseTypeEnum, int>{};
    void add(Map<ConstructUseTypeEnum, int>? byUse) =>
        byUse?.forEach((use, value) => xp[use] = (xp[use] ?? 0) + value);
    final sessions = sessionsByActivity ?? countedSessionsByActivity;
    for (final activityId in _creditedActivityIds(group, sessions.keys)) {
      for (final room in sessions[activityId] ?? const <Room>[]) {
        add((practiceXpByUseByRoom ?? cache.practiceXpByUseByRoom)[room.id]);
      }
    }
    for (final lemma in group.creditedLemmas) {
      add(cache.practiceXpByUseByLemma[lemma]);
    }
    return xp;
  }

  /// [group]'s speaking XP by construct use type over the same sessions as
  /// [missionXpBreakdown]'s speaking, so it adds up to that figure: the
  /// teacher dashboard tells call speech from voice messages by it. Speaking
  /// is in-room only, so no word adds to it. Pass [sessionsByActivity] as for
  /// [missionSkillXp], and [speakingXpByUseByRoom] as for [canDoProgress].
  Map<ConstructUseTypeEnum, int> missionSpeakingXpByUse(
    QuestObjectiveGroup group, {
    Map<String, List<Room>>? sessionsByActivity,
    Map<String, Map<ConstructUseTypeEnum, int>>? speakingXpByUseByRoom,
  }) {
    final byRoom =
        speakingXpByUseByRoom ?? MissionXpCache.instance.speakingXpByUseByRoom;
    final xp = <ConstructUseTypeEnum, int>{};
    final sessions = sessionsByActivity ?? countedSessionsByActivity;
    for (final activityId in _creditedActivityIds(group, sessions.keys)) {
      for (final room in sessions[activityId] ?? const <Room>[]) {
        byRoom[room.id]?.forEach(
          (use, value) => xp[use] = (xp[use] ?? 0) + value,
        );
      }
    }
    return xp;
  }

  /// Adds each of [skills]' XP into [into].
  static void _addSkills(
    Map<LearningSkillsEnum, int> into,
    Map<LearningSkillsEnum, int>? skills,
  ) => skills?.forEach(
    (skill, value) => into[skill] = (into[skill] ?? 0) + value,
  );

  /// [missionId]'s group in the first joined course in the learner's current
  /// language that carries it, as that course shows it (its copy, else its
  /// pins). Null when none does — a stale link, a course since left, or a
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

  /// The learner's own goal XP in [room]: the one figure the session board
  /// shows for anyone ([SessionXpRoomExtension.goalXpOf]).
  int _ownGoalXp(Room room) => switch (userID) {
    final userId? => room.goalXpOf(userId),
    null => 0,
  };
}
