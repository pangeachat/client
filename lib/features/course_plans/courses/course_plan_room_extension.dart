import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_language_lock.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/course_participants.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// A new Can-Do list a course is owed: "Add course plan" set out to move it to
/// [questId] while it had the list at [oldListRevision] (null: none it could
/// read, for [oldListProblem]).
class _OwedCanDoList {
  const _OwedCanDoList(this.questId, this.oldListRevision, this.oldListProblem);
  final String questId;
  final int? oldListRevision;
  final CourseListProblem? oldListProblem;
}

/// Courses whose plan "Add course plan" set out to change on this device before
/// their new Can-Do list was saved. It is marked before the plan is written,
/// since a write can reach the server and still fail on the way back. While a
/// course is on that quest and still has its old list, the next call saves the
/// new one even though the plan already matches. A list saved since, such as
/// a Content Studio publish or the failed save itself arriving after all, is
/// newer than the plan change and is kept. A plan write that never landed
/// leaves the course on another quest, which owes nothing.
final Map<String, _OwedCanDoList> _canDoListOwedAfterPlanChange = {};

/// How long "Add course plan" waits for its new plan to come back in sync.
const Duration _planSyncWait = Duration(seconds: 2);

/// This session's saves of a new course's own Can-Do list, by course. A save
/// that failed is dropped, so the next call tries again. One that succeeded is
/// kept, so a call made before the list is back from sync does not save it
/// twice.
final Map<String, Future<void>> _newCourseCanDoListSaves = {};

/// Forgets this session's Can-Do list saves, so each test starts clean.
@visibleForTesting
void resetCanDoListSavesForTest() {
  _canDoListOwedAfterPlanChange.clear();
  _newCourseCanDoListSaves.clear();
}

/// What the server, asked directly, says of a course's own Can-Do list. The
/// synced copy of a room can lag the server, and a list written over one that
/// lagged is lost with its dates, notes and removals (client#10346).
enum CourseListOnServer {
  /// The server has no list for the course, and has this account as a joined
  /// admin of it. The only answer a list is built on.
  absent,

  /// The server has a list, readable here or not.
  present,

  /// The server has the list's event with nothing in it: a list that was
  /// removed, as Matrix clears state.
  emptied,

  /// Not confirmed: no answer in time, a failed read, or an account the
  /// server does not have as a joined admin.
  unknown,
}

extension CoursePlanRoomExtension on Room {
  /// Asks the server whether this course has a Can-Do list, waiting at most
  /// [wait] ([QuestObjectivesLoader.serverReadWait] when null). A failed ask
  /// is reported here and answers [CourseListOnServer.unknown].
  ///
  /// "Not found" alone does not mean there is no list: a server answers an
  /// account that has left a room from the room as it was when they left. So
  /// absence counts only with a fresh read of this account's membership and
  /// power level beside it.
  Future<CourseListOnServer> courseListOnServer({Duration? wait}) async {
    final userId = client.userID;
    if (userId == null) return CourseListOnServer.unknown;
    try {
      return await _readCourseListOnServer(userId).timeoutNamed(
        wait ?? QuestObjectivesLoader.serverReadWait,
        'courseListOnServer',
      );
    } on TimeoutException catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'room_id': id},
        level: SentryLevel.warning,
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'room_id': id});
    }
    return CourseListOnServer.unknown;
  }

  Future<CourseListOnServer> _readCourseListOnServer(String userId) async {
    try {
      final list = await client.getRoomStateWithKey(
        id,
        PangeaEventTypes.courseMissions,
        '',
      );
      return list.isEmpty
          ? CourseListOnServer.emptied
          : CourseListOnServer.present;
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    final reads = await Future.wait([
      client.getRoomStateWithKey(id, EventTypes.RoomMember, userId),
      client.getRoomStateWithKey(id, EventTypes.RoomPowerLevels, ''),
    ]);
    final joined = reads[0]['membership'] == Membership.join.name;
    if (joined && _isAdminIn(reads[1], userId)) {
      return CourseListOnServer.absent;
    }
    ErrorHandler.logErrorOnce(
      key: 'course-list-absent-not-admin:$id',
      e:
          'Server has no Can-Do list for a course this account is not a '
          'joined admin of',
      data: {'room_id': id, 'joined': joined},
      level: SentryLevel.warning,
    );
    return CourseListOnServer.unknown;
  }

  /// Whether [powerLevels], the server's, make [userId] an admin, read as the
  /// SDK reads the synced ones ([Room.getPowerLevelByUserId]) where the room
  /// has them. A room's creators never change, so those come from the synced
  /// state. A room with no power levels is not read here: that read fails,
  /// which answers [CourseListOnServer.unknown].
  bool _isAdminIn(Map<String, Object?> powerLevels, String userId) {
    if (creatorUserIds.contains(userId) &&
        (int.tryParse(roomVersion ?? '') ?? 0) >= 12) {
      return true;
    }
    final level =
        powerLevels.tryGetMap<String, Object?>('users')?.tryGet<int>(userId) ??
        powerLevels.tryGet<int>('users_default') ??
        0;
    return level >= SpaceConstants.powerLevelOfAdmin;
  }

  CoursePlanEvent? get coursePlan {
    final event = getState(PangeaEventTypes.coursePlan);
    if (event == null) return null;
    return CoursePlanEvent.tryParse(event.content);
  }

  /// Course members available to fill an activity's roles, mirroring the start
  /// page's invite math: joined/invited/knocking members, plus the bot when it
  /// is not already a member (it fills one seat). Course-only — independent of
  /// any single activity — so callers compare it against each activity's
  /// `req.numberOfParticipants`. See
  /// `NotStartedSessionController.neededCourseParticipants`.
  Future<int> availableActivityParticipants() async {
    final participants = await requestParticipants(
      const [Membership.join, Membership.invite, Membership.knock],
      false,
      true,
    );
    final hasBot = participants.any((p) => p.id == BotName.byEnvironment);
    return participants.length + (hasBot ? 0 : 1);
  }

  /// The course's joined members other than this user, its admins and the bot,
  /// in the order its Participants list shows them. It reads the members
  /// already loaded, which [availableActivityParticipants] loads in full.
  List<User> get loadedCoursemates => CourseParticipants.from(
    getParticipants([Membership.join]),
  ).members.where((member) => member.id != client.userID).toList();

  String? activeActivityRoomId(String activityId) {
    for (final child in spaceChildren) {
      if (child.roomId == null) continue;
      final room = client.getRoomById(child.roomId!);
      if (room?.membership == Membership.join &&
          room?.activityId == activityId &&
          room!.hasPickedRole &&
          !room.hasCompletedRole) {
        return room.id;
      }
    }
    return null;
  }

  /// [targetLanguage] is required because the public course catalog filters on
  /// it: a course space whose plan event carries no `l2` is excluded from every
  /// language-filtered browse, so attaching a quest without it hides the course.
  ///
  /// When the actor is a course admin and the course needs a new Can-Do list
  /// (the quest changes, or the course has none), the new quest's list is
  /// read first. A course kept on its quest gets a list only when it has
  /// none: the server is asked right before the write
  /// ([courseListOnServer]), and a list found there is left as it is, which
  /// returns true so the caller can show it. A list the app cannot read is
  /// never written over on the same quest, and says so (client#10346). A
  /// server that cannot be asked throws [CanDoListNotSavedException]. For an
  /// admin, a synced plan other than the chosen quest, or none, is checked
  /// against the server's first, so the course's own quest is not taken for
  /// a new one.
  ///
  /// A read that fails throws [CanDoListNotSavedException] before anything
  /// is written, so the course keeps its quest and its list. Then the
  /// plan is written, then the list, so no reader pairs the new list with the
  /// old quest. A list that fails to save after the plan changed is owed, and
  /// the next call saves it unless a newer list arrived meanwhile
  /// ([_canDoListOwedAfterPlanChange]).
  ///
  /// Throws [CourseLanguageLockedException], before anything is read or
  /// written, when the course has students and [targetLanguage] is not its
  /// language. Throws [CanDoListNotSavedException], as early, when an admin
  /// changes the quest of a course whose list is newer than this build: the
  /// new list would replace one this build cannot read.
  Future<bool> addCourseToSpace(
    String courseId, {
    required String targetLanguage,
  }) async {
    await checkCourseLanguageAllows(targetLanguage);
    // An admin's device may not have synced the plan the course is on: one
    // that differs from the chosen quest is checked against the server's.
    final syncedPlan = coursePlan;
    final current = syncedPlan?.uuid == courseId || !isRoomAdmin
        ? syncedPlan
        : await _coursePlanOnServer(courseId);
    final planChanged = current?.uuid != courseId;
    final listRules = courseListRules;
    final listRevision = listRules.missions?.revision;
    final owedEntry = _canDoListOwedAfterPlanChange[id];
    final owed =
        owedEntry != null &&
        owedEntry.questId == courseId &&
        owedEntry.oldListRevision == listRevision &&
        owedEntry.oldListProblem == listRules.problem;
    if (isRoomAdmin &&
        planChanged &&
        listRules.problem == CourseListProblem.newerFormat) {
      throw CanDoListNotSavedException(
        save: CanDoListSave.newPlan,
        reason: CanDoListNotSavedReason.listNewerFormat,
        roomId: id,
        questId: courseId,
      );
    }
    // On its own quest a course is given a list only in place of none, owed
    // or not: the server says whether there is none.
    final buildsMissingList =
        !planChanged && listRules.problem == CourseListProblem.missing;
    final savesCanDoList =
        isRoomAdmin && (planChanged || owed || buildsMissingList);
    final outline = savesCanDoList
        ? await _readCanDoListSource(courseId, CanDoListSave.newPlan)
        : null;

    // Ensure students in course can launch activity rooms
    final powerLevels = Map<String, dynamic>.from(
      getState(EventTypes.RoomPowerLevels)?.content ?? {},
    );
    powerLevels['events'] ??= <String, dynamic>{};
    final events = Map<String, dynamic>.from(powerLevels['events']);
    if (events["m.space.child"] != 0) {
      events["m.space.child"] = 0;
      powerLevels['events'] = events;
      await client.setRoomStateWithKey(
        id,
        EventTypes.RoomPowerLevels,
        '',
        powerLevels,
      );
    }

    // A space's first plan makes it a new course, so it asks for a new course's
    // XP. Saved before the plan, so a failure here leaves the space as it was.
    final mode = teacherMode;
    if (getState(PangeaEventTypes.coursePlan) == null &&
        current == null &&
        mode.xpToCompleteObjective == null) {
      await setTeacherMode(
        mode.copyWith(xpToCompleteObjective: kNewCourseXpToCompleteObjective),
      );
    }

    final desired = CoursePlanEvent(uuid: courseId, l2: targetLanguage);
    // Rewrite when the language is missing or stale as well as when the quest
    // changes, so a space attached before `l2` was recorded is repaired here.
    if (planChanged || current?.l2 != desired.l2) {
      if (outline != null && planChanged) {
        _canDoListOwedAfterPlanChange[id] = _OwedCanDoList(
          courseId,
          listRevision,
          listRules.problem,
        );
      }
      final future = waitForRoomInSync();
      await client.setRoomStateWithKey(
        id,
        PangeaEventTypes.coursePlan,
        "",
        desired.toJson(),
      );
      if (coursePlan?.uuid != courseId) {
        // Bounded: this waits behind the admin's loading dialog, and a slow
        // sync must not keep it open (interaction-latency doc). The plan is on
        // the server, so the list is saved either way. Reported once a
        // session: a slow sync on a phone is common, and one event says so.
        try {
          await future.timeoutNamed(
            _planSyncWait,
            'waitForRoomInSync: add course plan',
          );
        } on TimeoutException catch (e, s) {
          ErrorHandler.logErrorOnce(
            key: 'add course plan: plan sync wait',
            e: e,
            s: s,
            data: {'room_id': id, 'quest_id': courseId},
          );
        }
      }
    }

    if (outline == null) {
      // Its admin asked for the list of the quest it is on, and it has one
      // the app cannot read: left alone, and said.
      final unreadable = switch (listRules.problem) {
        CourseListProblem.damaged => CanDoListNotSavedReason.listUnreadable,
        CourseListProblem.newerFormat =>
          CanDoListNotSavedReason.listNewerFormat,
        CourseListProblem.missing || null => null,
      };
      if (isRoomAdmin && unreadable != null) {
        throw CanDoListNotSavedException(
          save: CanDoListSave.newPlan,
          reason: unreadable,
          roomId: id,
          questId: courseId,
        );
      }
      return false;
    }
    if (buildsMissingList &&
        !await _serverHasNoCanDoList(courseId, CanDoListSave.newPlan)) {
      return true;
    }
    await _writeCanDoList(
      outline,
      questId: courseId,
      save: CanDoListSave.newPlan,
    );
    _canDoListOwedAfterPlanChange.remove(id);
    return false;
  }

  /// Saves a new course's own Can-Do list for [questId]. Its creator saves it
  /// right after the space exists, from the course-scoped list. Only a member
  /// of the course can read that list with the quest owner's private
  /// activities in it, so it cannot ride in the creation request.
  ///
  /// Does nothing when the course has a list, even one the app cannot read,
  /// so each step after creation can call it, and a call while a save is
  /// running joins that save ([_newCourseCanDoListSaves]). The server is
  /// asked right before the write, as for any list built in place of none
  /// ([courseListOnServer]): this is also called for a course found again by
  /// its quest, which may not be the one just created. Throws
  /// [CanDoListNotSavedException] when the list could not be saved. The
  /// course then has no list until a later call saves one.
  ///
  /// [questId] comes from the creation itself: right after the space arrives
  /// in sync its state can hold only `m.room.create`, so the plan event may
  /// not be readable here yet.
  Future<void> writeNewCanDoList(String questId) {
    if (courseListRules.problem != CourseListProblem.missing) {
      return Future.value();
    }
    final running = _newCourseCanDoListSaves[id];
    if (running != null) return running;
    final save = _saveNewCanDoList(questId);
    _newCourseCanDoListSaves[id] = save;
    return save.catchError((Object error, StackTrace stack) {
      _newCourseCanDoListSaves.remove(id);
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _saveNewCanDoList(String questId) async {
    // The SDK counts a room's creator as its admin even before the power
    // levels arrive in sync, so this holds for every course this account made.
    if (!isRoomAdmin) {
      throw CanDoListNotSavedException(
        save: CanDoListSave.newCourse,
        reason: CanDoListNotSavedReason.notAdmin,
        roomId: id,
        questId: questId,
      );
    }
    final outline = await _readCanDoListSource(
      questId,
      CanDoListSave.newCourse,
    );
    // A list that arrived during the read is the course's own, and so is one
    // the server has that the sync has not delivered.
    if (courseListRules.problem != CourseListProblem.missing) return;
    if (!await _serverHasNoCanDoList(questId, CanDoListSave.newCourse)) return;
    await _writeCanDoList(
      outline,
      questId: questId,
      save: CanDoListSave.newCourse,
    );
  }

  /// Whether the server says this course has no Can-Do list, asked right
  /// before one is built in place of none; false when it has one, which is
  /// kept. Throws [CanDoListNotSavedException] when the server has the list
  /// emptied or could not confirm, so nothing is written on a guess.
  Future<bool> _serverHasNoCanDoList(String questId, CanDoListSave save) async {
    final CanDoListNotSavedReason reason;
    switch (await courseListOnServer()) {
      case CourseListOnServer.absent:
        return true;
      case CourseListOnServer.present:
        return false;
      case CourseListOnServer.emptied:
        reason = CanDoListNotSavedReason.listUnreadable;
      case CourseListOnServer.unknown:
        reason = CanDoListNotSavedReason.listUnconfirmed;
    }
    throw CanDoListNotSavedException(
      save: save,
      reason: reason,
      roomId: id,
      questId: questId,
    );
  }

  /// The course's plan as the server has it, for a device whose synced state
  /// has none or another: null when the server has none. A failed ask is
  /// reported here and throws [CanDoListNotSavedException], since taking the
  /// course's own quest for a new one replaces its list.
  Future<CoursePlanEvent?> _coursePlanOnServer(String questId) async {
    try {
      final content = await client
          .getRoomStateWithKey(id, PangeaEventTypes.coursePlan, '')
          .timeoutNamed(
            QuestObjectivesLoader.serverReadWait,
            'coursePlanOnServer',
          );
      return CoursePlanEvent.tryParse(Map<String, dynamic>.from(content));
    } on TimeoutException catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'room_id': id},
        level: SentryLevel.warning,
      );
      throw _planUnconfirmed(questId, e);
    } catch (e, s) {
      if (e is MatrixException && e.error == MatrixError.M_NOT_FOUND) {
        return null;
      }
      ErrorHandler.logError(e: e, s: s, data: {'room_id': id});
      throw _planUnconfirmed(questId, e);
    }
  }

  CanDoListNotSavedException _planUnconfirmed(String questId, Object cause) =>
      CanDoListNotSavedException(
        save: CanDoListSave.newPlan,
        reason: CanDoListNotSavedReason.listUnconfirmed,
        roomId: id,
        questId: questId,
        cause: cause,
      );

  /// [questId]'s list as this course shows it to its members
  /// ([courseScopedOutline]), with the activities its pins name, the source
  /// of its own Can-Do list. Throws [CanDoListNotSavedException] when it
  /// cannot be read.
  Future<QuestOutline> _readCanDoListSource(
    String questId,
    CanDoListSave save,
  ) async {
    final read = await courseScopedOutline(
      questId,
      id,
      activityIds: {
        for (final ids
            in teacherMode.pinnedActivitiesByObjective?.values ??
                const <List<String>>[])
          ...ids,
      },
    );
    final failure = read.asError;
    if (failure == null) return read.asValue!.value;
    throw CanDoListNotSavedException(
      save: save,
      reason: CanDoListNotSavedReason.ofReadFailure(failure.error),
      roomId: id,
      questId: questId,
      cause: failure.error,
    );
  }

  /// Writes the course's own Can-Do list from [outline]: each Can-Do with this
  /// space's pins, else the plan's selection, with the plan's notes
  /// ([CourseMissionsEvent.snapshotOf]). A revision above the old list's lets
  /// open surfaces refresh. Callers write it only as an admin: a new course
  /// takes it from nobody else.
  ///
  /// The list is version 1; the homeserver slices it into cities as it lands
  /// (synapse-pangea-chat course-trip doc).
  Future<void> _writeCanDoList(
    QuestOutline outline, {
    required String questId,
    required CanDoListSave save,
  }) async {
    final longNotes = CourseMissionsEvent.longNoteLoIds(outline);
    if (longNotes.isNotEmpty) {
      ErrorHandler.logError(
        e: 'Plan note too long for a Can-Do list; left out of it',
        data: {'room_id': id, 'lo_ids': longNotes},
        level: SentryLevel.warning,
      );
    }
    final snapshot = CourseMissionsEvent.snapshotOf(
      outline,
      pins: teacherMode.pinnedActivitiesByObjective,
      revision: (courseMissions?.revision ?? 0) + 1,
    );
    try {
      await client.setRoomStateWithKey(
        id,
        PangeaEventTypes.courseMissions,
        '',
        snapshot.toJson(),
      );
    } catch (e) {
      throw CanDoListNotSavedException(
        save: save,
        reason: CanDoListNotSavedReason.writeFailed,
        roomId: id,
        questId: questId,
        cause: e,
      );
    }
  }

  TeacherModeModel get teacherMode {
    final state = getState(PangeaEventTypes.teacherMode);
    if (state == null) {
      return const TeacherModeModel(enabled: false);
    }
    return TeacherModeModel.fromJson(state.content);
  }

  bool get isTeacherMode => teacherMode.enabled && isRoomAdmin;

  /// The XP that completes a Mission in this course now: the instructor's
  /// number, else the default.
  int get xpToCompleteMission =>
      teacherMode.xpToCompleteObjective ?? kDefaultXpToCompleteObjective;

  Future<void> setTeacherMode(TeacherModeModel model) async {
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.teacherMode,
      '',
      model.toJson(),
    );
  }
}
