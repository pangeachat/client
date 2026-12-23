import 'dart:async';

import 'package:async/async.dart' show Result;
import 'package:matrix/matrix.dart' hide Result;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_completion_replay.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/world/joined_objective_cache.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// Keeps the learner's records in their analytics room: their best XP and
/// stars on every Mission ([CanDoStars], #10087), and a progress record
/// ([CourseProgressEvent]) for each joined course, for the teacher dashboard
/// (client#9643). Checked after every analytics upload, when a session's goals
/// are awarded and when one is saved; a record is written only when one of its
/// figures changed. Between uploads it is also checked as the learner's Mission
/// XP moves, and written only for a new star or a Mission newly complete
/// ([update]). A completion the app did not see happen gets its date replayed
/// from the learner's history ([MissionCompletionReplay]).
class CourseProgressWriter {
  /// The learner's cap-filtered uses in a language, read only when a
  /// completion date has to be replayed.
  final Future<List<OneConstructUse>> Function(String language) _readUses;

  /// Completes once no analytics upload is in flight, with whether the device
  /// then holds each of the learner's uses in a language once. An upload holds
  /// its uses on the device twice until it ends (#9932), and one that never
  /// finished may leave them so until the next (#9964).
  final Future<bool> Function(String language) _usesHeldOnce;

  CourseProgressWriter({
    required Future<List<OneConstructUse>> Function(String language) readUses,
    Future<bool> Function(String language) usesHeldOnce = _noUpload,
    Duration outlineReadTimeout = _defaultOutlineReadTimeout,
  }) : _readUses = readUses,
       _usesHeldOnce = usesHeldOnce,
       _outlineReadTimeout = outlineReadTimeout;

  static Future<bool> _noUpload(String language) async => true;

  Future<void>? _inflight;
  Room? _queuedRoom;
  String? _queuedLanguage;
  bool _queuedNewCompletionsOnly = false;

  /// What this run last wrote per course: until the room's state carries it,
  /// a check would otherwise read the older record and date a completion a
  /// second time, and once it does, it tells this copy's write from another
  /// copy's ([CourseProgressEvent.storedFor]).
  final Map<String, CourseProgressEvent> _written = {};

  /// The highest stars record this copy has read or written, by analytics
  /// room. The record only goes up, so when the room's falls behind this, as
  /// another copy writing from an older one makes it, it is written again.
  final Map<String, CanDoStars> _heldStars = {};

  /// Courses, Missions and numbers whose replay found no date this run, so a
  /// failing replay isn't repeated after every upload.
  final Set<String> _unreplayable = {};

  /// How long the check waits for a course's outline before it goes on
  /// without it: the read goes over the network.
  final Duration _outlineReadTimeout;
  static const _defaultOutlineReadTimeout = Duration(seconds: 5);

  /// How long a course whose outline read failed is skipped, so a failing
  /// read is retried at this pace rather than on every check.
  static const _outlineRetryAfter = Duration(minutes: 10);

  /// When each course whose outline read last failed may be read again.
  final Map<String, DateTime> _outlineRetryAt = {};

  /// Checks the courses in [language] and writes their records to
  /// [analyticsRoom], that language's analytics room. A check asked for while
  /// one runs runs once more after it, so the last change is never missed.
  ///
  /// With [newCompletionsOnly], a course is written only when a Mission shows
  /// complete that its record does not, and the stars only when there is a new
  /// one or the room's record fell behind: the records are what keep a best,
  /// and XP from a session still running comes off if the learner leaves it,
  /// which can be before the next upload writes them.
  Future<void> update(
    Room analyticsRoom,
    String language, {
    bool newCompletionsOnly = false,
  }) {
    final inflight = _inflight;
    if (inflight != null) {
      // The waiting check is full if any check it stands for is.
      _queuedNewCompletionsOnly =
          newCompletionsOnly &&
          (_queuedRoom == null || _queuedNewCompletionsOnly);
      _queuedRoom = analyticsRoom;
      _queuedLanguage = language;
      return inflight;
    }
    return _inflight = _run(analyticsRoom, language, newCompletionsOnly);
  }

  Future<void> _run(
    Room analyticsRoom,
    String language,
    bool newCompletionsOnly,
  ) async {
    try {
      await _check(analyticsRoom, language, newCompletionsOnly);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'analyticsRoomId': analyticsRoom.id, 'language': language},
      );
    } finally {
      _inflight = null;
      final queuedRoom = _queuedRoom;
      final queuedLanguage = _queuedLanguage;
      final queuedNewCompletionsOnly = _queuedNewCompletionsOnly;
      _queuedRoom = null;
      _queuedLanguage = null;
      _queuedNewCompletionsOnly = false;
      if (queuedRoom != null && queuedLanguage != null) {
        unawaited(
          update(
            queuedRoom,
            queuedLanguage,
            newCompletionsOnly: queuedNewCompletionsOnly,
          ),
        );
      }
    }
  }

  Future<void> _check(
    Room analyticsRoom,
    String language,
    bool newCompletionsOnly,
  ) async {
    final cache = MissionXpCache.instance..ensureWired();
    // Before the learner's XP has been read every Mission reads as zero, and
    // writing that would be wrong. The next upload checks again.
    if (!cache.hasReadFor(language)) return;
    final client = analyticsRoom.client;
    // The records aren't loaded with the room at startup, since only the
    // learner's own app reads them; read the room's state in full first, or
    // what they hold would be missed and overwritten.
    if (analyticsRoom.partial) await analyticsRoom.postLoad();
    final mergesRead = CanDoMergesRepo.read().timeout(
      _outlineReadTimeout,
      // silent-ok: a slow read is not a failed one, which reports itself. The
      // cache tells its listeners once it lands, and that checks again.
      onTimeout: () => false,
    );
    // Every course before any figure: a Mission's total is over all of them.
    final reads = await Future.wait([
      for (final course in client.joinedCourseRooms.where(
        CourseLanguageScope.courseInTargetLanguage,
      ))
        _outlineOf(course, analyticsRoom, language),
    ]);
    final mergesKnown = await mergesRead;
    final appVersion = await _appVersion();
    // Uses counted twice would raise a best that never comes back down. The
    // next upload clears them and checks again.
    if (!await _usesHeldOnce(language)) return;
    // The reads can take seconds, and a learner who logs out meanwhile leaves
    // a client with no session to read their progress or write it; one who
    // switches language, another language's XP.
    if (!client.isLogged() || !cache.hasReadFor(language)) return;

    // Every figure is taken in one go, with no await between them. A session's
    // goals leave with its plan, which can lapse between two reads, and the
    // XP moves as the learner plays, so figures read apart would not add up
    // (#10114).
    final courses = [
      for (final (:course, :outline, read: _) in reads)
        if (outline != null)
          (
            room: course,
            outline: outline.toCourseLoOutline(
              xpToComplete: course.xpToCompleteMission,
            ),
          ),
    ];
    final totals = client.canDoTotals([
      for (final course in courses) course.outline,
    ]);
    final storedStars = analyticsRoom.canDoStars;
    final heldStars = switch ((storedStars, _heldStars[analyticsRoom.id])) {
      (final stored?, final held) => stored.mergedWith(held),
      (null, final held) => held,
    };
    // Counts a session still running too: XP counts as it is earned, and leaving
    // a session takes no star away (org can-do-progress doc, "Stars").
    final stars = CanDoStars.current(
      stored: heldStars,
      totals: totals,
      courseRecords: [
        ...analyticsRoom.courseProgressRecords,
        // Written since, and not synced back yet.
        for (final course in courses) ?_written[course.room.id],
      ],
    );
    final canDos = {
      for (final course in courses)
        course.room.id: client.canDoProgress(
          course.outline,
          course: course.room,
          totals: totals,
          stars: stars,
        ),
    };
    final awaitingPlans = client.countedSessionActivitiesAwaitingPlan;

    if (heldStars != null) _heldStars[analyticsRoom.id] = heldStars;
    // With a plan or a course still loading, or the merged Missions unknown, a
    // session counts for less than it will, or toward fewer Missions, and so do
    // the totals.
    final settled =
        mergesKnown &&
        reads.every((read) => read.read) &&
        !await _stillLoading(awaitingPlans);
    if (settled &&
        (newCompletionsOnly
            ? stars.total > (storedStars?.total ?? 0) ||
                  (heldStars?.isAbove(storedStars) ?? false)
            : stars.isAbove(storedStars))) {
      await analyticsRoom.setCanDoStars(stars);
      _heldStars[analyticsRoom.id] = stars;
    }

    MissionCompletionReplay? replay;
    for (final (room: course, :outline) in courses) {
      if (!client.isLogged()) return;
      final now = DateTime.now().toUtc();
      final (record: stored, :byAnotherCopy) = CourseProgressEvent.storedFor(
        synced: analyticsRoom.courseProgress(course.id),
        ownLast: _written[course.id],
        now: now,
      );
      var next = CourseProgressEvent.after(
        stored: stored,
        byAnotherCopy: byAnotherCopy,
        xpToComplete: outline.xpToComplete,
        canDos: canDos[course.id]!,
        now: now,
        appVersion: appVersion,
      );
      // Checked before the replay below, which reads the learner's whole
      // history.
      if (newCompletionsOnly && !next.completesMoreThan(stored)) continue;
      // Replayed before everything has loaded, a completion would be dated too
      // late, and a stored date is kept: it stays undated until a check that
      // has it all.
      if (settled) {
        final awaiting = [
          for (final missionId in next.awaitingReplay)
            if (!_unreplayable.contains(_replayKey(outline, course, missionId)))
              missionId,
        ];
        if (awaiting.isNotEmpty) {
          final history = replay ??= MissionCompletionReplay(
            uses: await _readUses(language),
            totals: totals,
          );
          next = next.withReplayedDates(
            await _replayedDates(history, totals, outline, course, awaiting),
          );
        }
      }
      if (!next.changedSince(stored)) continue;
      // Written before everything has loaded, the record would lose the XP
      // still to come until the next check put it back (ADMIN-DASH-API-1W), so
      // a lower figure waits; a higher one is written.
      if (!settled && next.lowersXpOf(stored)) continue;
      await analyticsRoom.setCourseProgress(course.id, next);
      _written[course.id] = next;
    }
  }

  static String _replayKey(
    CourseLoOutline outline,
    Room course,
    String missionId,
  ) => '${course.id}|$missionId|${outline.xpToComplete}';

  /// When each of [missionIds] first had the XP [course] asks for, replayed
  /// from history, one Mission at a time with a frame let through between
  /// them. A Mission whose replay finds no such moment is left undated.
  Future<Map<String, DateTime>> _replayedDates(
    MissionCompletionReplay replay,
    CanDoTotals totals,
    CourseLoOutline outline,
    Room course,
    List<String> missionIds,
  ) async {
    final dates = <String, DateTime>{};
    for (final missionId in missionIds) {
      await Future<void>.delayed(Duration.zero);
      final at = replay.firstReached(missionId, outline.xpToComplete);
      if (at != null) {
        dates[missionId] = at;
        continue;
      }
      _unreplayable.add(_replayKey(outline, course, missionId));
      // Complete by a best the learner's XP has since fallen below, the moment
      // is no longer in their history. With the XP still there some moment
      // reached it, and finding none means the replay and the total disagree.
      if (totals.xpOf(missionId).total < outline.xpToComplete) continue;
      ErrorHandler.logErrorOnce(
        key: 'course-progress-replay:${course.id}:$missionId',
        e: 'A complete Mission\'s replayed history never reaches its threshold',
        data: {'courseRoomId': course.id, 'missionId': missionId},
        level: SentryLevel.warning,
      );
    }
    return dates;
  }

  /// Whether the plan of any of [activityIds] is still to load
  /// ([QuestsClientExtension.countedSessionActivitiesAwaitingPlan]). An
  /// activity the backend has removed never loads, so it isn't waited on.
  Future<bool> _stillLoading(Set<String> activityIds) async {
    for (final activityId in activityIds) {
      if (!await ActivityPlanRepo.instance.isConfirmedRemoved(activityId)) {
        return true;
      }
    }
    return false;
  }

  /// [course]'s outline as the course shows it, read the way the course page
  /// reads it, and whether it has been read. Read with no outline, the course's
  /// quest is gone or it has no Can-Do list it can read. Not read when the read fails, which is reported, while a
  /// failed read waits to be retried, or while the read is slower than
  /// [_outlineReadTimeout]: [language] is checked again once it lands.
  Future<_CourseRead> _outlineOf(
    Room course,
    Room analyticsRoom,
    String language,
  ) async {
    final _CourseRead notRead = (course: course, outline: null, read: false);
    final questId = course.coursePlan?.uuid;
    if (questId == null) return notRead;
    final retryAt = _outlineRetryAt[course.id];
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return notRead;
    final rules = course.courseListRules;
    // A course with no list it can read shows no Can-Dos (client#9828), so it
    // has no progress to write. That is an answer, as a quest that is gone is:
    // left unread, one such course would hold back the learner's stars and
    // completion dates in all the others.
    // silent-ok: the course page reports it.
    if (rules.problem != null) {
      return (course: course, outline: null, read: true);
    }
    final read = QuestRepo.outline(
      questId,
      courseRoomId: course.id,
      courseLoIds: rules.missions?.allLoIds ?? const {},
      copyRevision: rules.revision,
      activityIds: rules.activityIds,
    );
    final Result<QuestOutline> result;
    try {
      result = await read.timeout(_outlineReadTimeout);
    } on TimeoutException {
      // silent-ok: a slow read is not a failed one. It keeps running, the
      // course is checked again once it lands, and a failure is reported then.
      unawaited(
        read.then((landed) {
          if (_settled(course.id, questId, landed)) {
            unawaited(update(analyticsRoom, language));
          }
        }),
      );
      return notRead;
    }
    return (
      course: course,
      outline: result.result?.forRules(rules),
      read: _settled(course.id, questId, result),
    );
  }

  /// Whether a finished read answered: with an outline, or that the quest is
  /// gone. A failure is reported, and [courseRoomId] waits for its retry.
  bool _settled(
    String courseRoomId,
    String questId,
    Result<QuestOutline> result,
  ) {
    final error = result.error;
    if (result.result != null || error is MissingQuestException) {
      _outlineRetryAt.remove(courseRoomId);
      return true;
    }
    _outlineFailed(
      courseRoomId,
      questId,
      error ?? MissingQuestException(),
      StackTrace.current,
    );
    return false;
  }

  /// Reports [courseRoomId]'s failed outline read and skips the course until
  /// [_outlineRetryAfter] has passed.
  void _outlineFailed(
    String courseRoomId,
    String questId,
    Object error,
    StackTrace stack,
  ) {
    _outlineRetryAt[courseRoomId] = DateTime.now().add(_outlineRetryAfter);
    // Its own key and tag, so a skipped write is counted apart from the map's
    // and the course page's failures on the same outline.
    unawaited(
      reportCourseOutlineFailure(
        courseRoomId,
        questId,
        error,
        stack,
        keyPrefix: 'course-progress-outline',
        tags: const {'check': 'course_progress'},
      ),
    );
  }

  static Future<String> _appVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version}+${info.buildNumber}';
  }
}

/// One joined course as a check reads it ([CourseProgressWriter._outlineOf]).
typedef _CourseRead = ({Room course, QuestOutline? outline, bool read});
