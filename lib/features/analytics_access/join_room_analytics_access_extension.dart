import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/analytics_constants.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/analytics_access/grant_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/quests/repo/quest_plans_repo.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Per client, the teachers it has asked the server to let into an account's
/// analytics, by `<user id> <course id>`. They count as let in from then on, as
/// the learner is told on joining: sync shows them there only a moment later.
/// Those of a request that failed, which is reported, still count until the app
/// restarts.
final Expando<Map<String, Set<String>>> _teachersLetIn = Expando();

/// The client whose [_teachersLetIn] changed.
final StreamController<Client> _teachersLetInChanges =
    StreamController.broadcast();

class JoinResponse {
  final String roomId;

  /// Whether the server said the account was in the room before the app
  /// joined it. It says so for a member using their class code again, and for
  /// anyone it joined itself: a student opening an emailed invitation, or a
  /// teacher, whom it makes an admin a moment after the join. That power
  /// level can reach this device after the join does, so only then is the
  /// local room not trusted to say who is a teacher (#10359).
  final bool alreadyJoined;

  const JoinResponse({required this.roomId, this.alreadyJoined = false});
}

extension JoinRoomAnalyticsAccessClientExtension on Client {
  /// How long a join waits for sync to bring the joined room.
  @visibleForTesting
  static Duration syncWait = const Duration(seconds: 10);

  Future<JoinResponse> joinRoomWithAccessCheck(
    String roomIdOrAlias, {
    List<String>? serverName,
    List<String>? via,
    String? reason,
    ThirdPartySigned? thirdPartySigned,
  }) async {
    final resp = await joinRoom(
      roomIdOrAlias,
      serverName: serverName,
      via: via,
      reason: reason,
      thirdPartySigned: thirdPartySigned,
    );

    await _loadRoom(resp);
    return JoinResponse(roomId: resp);
  }

  Future<JoinResponse> joinRoomByIdWithAccessCheck(
    String roomId, {
    String? reason,
    ThirdPartySigned? thirdPartySigned,
  }) async {
    final resp = await joinRoomById(
      roomId,
      reason: reason,
      thirdPartySigned: thirdPartySigned,
    );
    await _loadRoom(resp);
    return JoinResponse(roomId: roomId);
  }

  /// The joined room from local state, waiting briefly for sync to surface it.
  /// Null when sync is still lagging — NOT a failure: every caller runs after
  /// a join API call that already succeeded, so the membership is real and the
  /// local room list just hasn't caught up. A freshly-booted client (a class
  /// join link IS a fresh page load) routinely takes longer than this to chew
  /// through its initial sync; failing the flow here stranded the user on the
  /// join page as a secret member of the course (#7579).
  Future<Room?> _loadRoom(String roomId) async {
    final room = getRoomById(roomId);
    if (room == null || room.membership != Membership.join) {
      try {
        await waitForRoomInSync(roomId, join: true).timeout(syncWait);
      } on TimeoutException {
        // A join the server accepted as a no-op (we were already in) sends no
        // sync, so take the room from the server (#10069).
        final room = await _loadJoinedRoomOrNull(roomId);
        if (room != null) return room;
        // Sync lag, not a failed join — proceed without the local room. The
        // callers' post-join step needs that room, so it runs once it lands.
        unawaited(
          JoinRoomAnalyticsAccessHandler.handleOnceSynced(this, roomId),
        );
      }
    }
    return getRoomById(roomId);
  }

  /// The room from the server, or null when it can't be read; the join
  /// stands either way, so a failed read is reported and the caller goes on
  /// as for sync lag.
  Future<Room?> _loadJoinedRoomOrNull(String roomId) async {
    try {
      return await loadJoinedRoomFromServer(roomId);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': roomId});
      return null;
    }
  }

  LanguageModel? _languageByCode(String? langCode) {
    if (langCode == null || langCode.isEmpty) return null;
    return PLanguageStore.byLangCode(langCode) ??
        LanguageModel(langCode: langCode, displayName: langCode);
  }

  /// The course's target language. Prefer the course room's OWN
  /// `pangea.course_plan` `l2` (already in local state — no network, so it works
  /// on a lagging fresh-page-load sync); fall back to the localized plan fetch.
  Future<LanguageModel?> getCourseLanguage(Room room) async {
    final coursePlan = room.coursePlan;
    final languageFromRoom = _languageByCode(coursePlan?.l2);
    if (languageFromRoom != null) return languageFromRoom;

    final courseId = coursePlan?.uuid;
    return courseId == null ? null : _getCourseLanguageByCourseId(courseId);
  }

  Future<LanguageModel?> _getCourseLanguageByCourseId(String courseId) async {
    final course = await QuestPlansRepo.get(courseId);
    return _languageByCode(course?.targetLanguage);
  }

  /// The analytics room id for [lang] recorded in the student's server-side
  /// `pangea.analytics_profile` — the SAME source the teacher dashboard reads
  /// to resolve a student's analytics room. Not checked to be a room they
  /// created (see [grantInstructorsAnalyticsAccess]). Fetched fresh (no cache)
  /// so it does NOT depend on the analytics room having surfaced in the local
  /// sync. Matches both the short and full language-code keys the profile may
  /// use. Null when the profile has no room for the language, or on error.
  Future<String?> _ownAnalyticsRoomIdFromPublicProfile(
    LanguageModel lang,
  ) async {
    try {
      final userId = userID;
      if (userId == null) return null;

      final profile = await getUserProfile(userId, maxCacheAge: Duration.zero);
      final analyticsProfile =
          profile.additionalProperties[PangeaEventTypes.profileAnalytics];
      if (analyticsProfile is! Map) return null;

      final analytics = analyticsProfile[AnalyticsConstants.analytics];
      if (analytics is! Map) return null;

      final entry = analytics[lang.langCodeShort] ?? analytics[lang.langCode];
      if (entry is! Map) return null;

      final roomId = entry[AnalyticsConstants.analyticsRoomId];
      return roomId is String && roomId.isNotEmpty ? roomId : null;
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"requested_lang": lang.langCode},
      );
      return null;
    }
  }

  /// The teachers of [course] let into the learner's analytics since the app
  /// started, though sync may not show them there yet. A teacher added to the
  /// course after that is not let in.
  Set<String> teachersLetIn(Room course) =>
      _teachersLetIn[this]?['$userID ${course.id}'] ?? const {};

  /// Fires when [teachersLetIn] changes for one of the learner's courses.
  Stream<void> get onTeachersLetIn =>
      _teachersLetInChanges.stream.where((client) => client == this);

  void _rememberTeachersLetIn(Room course) {
    (_teachersLetIn[this] ??= {})['$userID ${course.id}'] = course.teacherIds;
    _teachersLetInChanges.add(this);
  }

  Future<void> grantInstructorsAnalyticsAccess(String roomId) async {
    try {
      final room = getRoomById(roomId);
      if (room == null) {
        ErrorHandler.logError(
          e: "Room is null in _grantAnalyticsAccess",
          data: {"analytics_access_room_id": roomId},
        );
        return;
      }

      // The join-time grant is the course toggle's route. On a course with
      // the toggle off, access is asked for by an instructor and allowed by
      // the student instead, and the server refuses this grant (#9270).
      if (!room.requiresMyAnalytics) return;

      final courseId = room.coursePlan?.uuid;
      if (courseId == null) {
        Logs().w("Room without courseID in _grantAnalyticsAccess");
        return;
      }
      _rememberTeachersLetIn(room);

      final languageModel = await getCourseLanguage(room);
      if (languageModel == null) {
        ErrorHandler.logError(
          e: "Failed to derive language model from course target language",
          data: {"course_id": courseId},
        );
        return;
      }

      // Resolve the analytics room to grant the instructor into. Prefer the
      // local canonical room: it is the room analytics writes to, and it is
      // checked to be one this student created. The id recorded in their
      // analytics profile (`pangea.analytics_profile`) is not — a profile can
      // carry a room id copied from another account (#8531), and the server
      // refuses a room the caller did not create, so preferring it left the
      // instructors out of the student's own room (CLIENT-EFF). The recorded
      // id, fetched fresh, is the fallback for a room that has not surfaced in
      // the local sync yet: using ONLY the local room on a required-course
      // join (a fresh page load whose initial sync lags) never called the
      // grant module, and the instructor stayed "pending"/"awaiting" on the
      // dashboard forever (admin-dash#35, scenario 2).
      final analyticsRoomId =
          ownAnalyticsRoomLocal(lang: languageModel)?.id ??
          await _ownAnalyticsRoomIdFromPublicProfile(languageModel);
      if (analyticsRoomId == null) {
        // Genuinely no analytics room for this language yet (the student has not
        // studied it). NOT the bug above: a later first-practice creates the
        // room and `grantAnalyticsAccessByAnalyticsRoom` (fired on room
        // creation) grants the instructors then.
        Logs().w(
          "User has no analytics room for course target language ${languageModel.langCode}",
        );
        return;
      }

      await grantInstructorAnalyticsAccess(roomId, analyticsRoomId);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"joining_room_id": roomId},
        level: PangeaHttpException.severityOf(e),
      );
    }
  }

  Future<void> grantAnalyticsAccessByAnalyticsRoom(
    String analyticsRoomId,
    String analyticsLangCode,
  ) async {
    try {
      // A snapshot: the loop awaits, and sync replaces rooms meanwhile.
      final courses = rooms
          .where((r) => r.requiresMyAnalytics && r.coursePlan != null)
          .toList();

      final grantFutures = <Future>[];
      for (final course in courses) {
        // The same lookup the join-time grant uses: the course room's own
        // `pangea.course_plan` l2 first, the course-plan read only as a
        // fallback. Reading only the CMS skipped this grant for a new student
        // whenever that read failed or did not parse, so the instructors were
        // never granted (the join-time grant had no analytics room to grant).
        final lang = await getCourseLanguage(course);
        if (lang == null) {
          ErrorHandler.logError(
            e: "Course language unresolved; analytics grant skipped",
            data: {
              "course_room_id": course.id,
              "course_id": course.coursePlan?.uuid,
              "analytics_room_id": analyticsRoomId,
              "analytics_lang_code": analyticsLangCode,
            },
          );
          continue;
        }
        if (lang.langCodeShort == analyticsLangCode) {
          _rememberTeachersLetIn(course);
          grantFutures.add(
            grantInstructorAnalyticsAccess(course.id, analyticsRoomId),
          );
        }
      }
      await Future.wait(grantFutures);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          "analytics_room_id": analyticsRoomId,
          "analytics_lang_code": analyticsLangCode,
        },
        level: PangeaHttpException.severityOf(e),
      );
    }
  }
}

extension JoinRoomAnalyticsAccessRoomExtension on Room {
  Future<JoinResponse?> joinWithAccessCheck() async {
    await join();
    await client._loadRoom(id);
    return JoinResponse(roomId: id);
  }
}
