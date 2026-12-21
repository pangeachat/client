import 'dart:async';

import 'package:matrix/matrix.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_completion_replay.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/world/joined_objective_cache.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// Keeps a progress record ([CourseProgressEvent]) for each joined course in
/// the learner's analytics room, for the teacher dashboard (client#9643).
/// Checked after every analytics upload, when a session's goals are awarded
/// and when one is saved; a course is written only when one of its figures
/// changed. Between uploads it is also checked as the learner's Mission XP
/// moves, and written only for a Mission newly complete ([update]). A Mission
/// already complete when its course's record began gets its date replayed
/// from the learner's history ([MissionCompletionReplay]).
class CourseProgressWriter {
  /// The learner's cap-filtered uses in a language, read only when a
  /// completion date has to be replayed.
  final Future<List<OneConstructUse>> Function(String language) _readUses;

  /// Completes once no analytics upload is in flight. An upload holds its
  /// uses on the device twice until it ends, and the Mission XP read meanwhile
  /// counts them twice (#9932).
  final Future<void> Function() _uploadEnded;

  CourseProgressWriter({
    required Future<List<OneConstructUse>> Function(String language) readUses,
    Future<void> Function() uploadEnded = _noUpload,
    Duration outlineReadTimeout = _defaultOutlineReadTimeout,
  }) : _readUses = readUses,
       _uploadEnded = uploadEnded,
       _outlineReadTimeout = outlineReadTimeout;

  static Future<void> _noUpload() async {}

  Future<void>? _inflight;
  Room? _queuedRoom;
  String? _queuedLanguage;
  bool _queuedNewCompletionsOnly = false;

  /// What this run last wrote per course: until the room's state carries it,
  /// a check would otherwise read the older record and date a completion a
  /// second time, and once it does, it tells this copy's write from another
  /// copy's ([CourseProgressEvent.storedFor]).
  final Map<String, CourseProgressEvent> _written = {};

  /// Course and Mission pairs whose replay found no date this run, so a
  /// failing replay isn't repeated after every upload.
  final Set<String> _unreplayable = {};

  /// How long the check waits for a course's outline before it moves on to
  /// the next course: the read goes over the network.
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
  /// complete that its record does not: the record is what keeps a Mission
  /// complete, and XP from a session still running comes off if the learner
  /// leaves it, which can be before the next upload writes the record.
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
    await _uploadEnded();
    final cache = MissionXpCache.instance..ensureWired();
    // Before the learner's XP has been read every Mission reads as zero, and
    // writing that would be wrong. The next upload checks again.
    if (!cache.hasReadFor(language)) return;
    final client = analyticsRoom.client;
    final courses = client.joinedCourseRooms
        .where(CourseLanguageScope.courseInTargetLanguage)
        .toList();
    if (courses.isEmpty) return;
    // The records aren't loaded with the room at startup, since only the
    // learner's own app reads them; read the room's state in full first, or
    // a stored completion date would be missed and overwritten.
    if (analyticsRoom.partial) await analyticsRoom.postLoad();
    // The sessions are read once, for the ring, the split and the replay: a
    // session's goals leave with its plan, which can lapse between two reads
    // or during the awaits below, and the figures would part (#10114).
    final sessionsByActivity = client.countedSessionsByActivity;
    final sessions = client.sessionXpOf(sessionsByActivity);
    final xpByActivity = client.userXpByActivity(
      cache.creditedXpByRoom,
      sessions: sessions,
    );
    final byActivity = client.cachedXpBreakdownOf(sessions);
    // Read with [byActivity], before the awaits below: practice and speaking
    // by use read after them could part from the breakdown figures they
    // split. The cache replaces its maps rather than editing them, so these
    // hold still.
    final practiceXpByUseByRoom = cache.practiceXpByUseByRoom;
    final speakingXpByUseByRoom = cache.speakingXpByUseByRoom;
    final awaitingPlan = await _awaitingPlan(client);
    final appVersion = await _appVersion();
    MissionCompletionReplay? replay;
    for (final course in courses) {
      final outline = await _outlineOf(course, analyticsRoom, language);
      if (outline == null) continue;
      // The read can take seconds, and a learner who logs out meanwhile
      // leaves a client with no session to read their progress or write it.
      if (!client.isLogged()) return;
      final xpToComplete =
          course.teacherMode.xpToCompleteObjective ??
          kDefaultXpToCompleteObjective;
      final now = DateTime.now().toUtc();
      final (record: stored, :byAnotherCopy) = CourseProgressEvent.storedFor(
        synced: analyticsRoom.courseProgress(course.id),
        ownLast: _written[course.id],
        now: now,
      );
      var next = CourseProgressEvent.after(
        stored: stored,
        byAnotherCopy: byAnotherCopy,
        xpToComplete: xpToComplete,
        canDos: client.canDoProgress(
          outline,
          xpToComplete: xpToComplete,
          xpByActivity: xpByActivity,
          byActivity: byActivity,
          recorded: stored?.canDos ?? const {},
          sessionsByActivity: sessionsByActivity,
          practiceXpByUseByRoom: practiceXpByUseByRoom,
          speakingXpByUseByRoom: speakingXpByUseByRoom,
        ),
        now: now,
        appVersion: appVersion,
      );
      // Checked before the replay below, which reads the learner's whole
      // history.
      if (newCompletionsOnly && !next.completesMoreThan(stored)) continue;
      final awaiting = [
        for (final missionId in next.awaitingReplay)
          if (!_unreplayable.contains('${course.id}|$missionId')) missionId,
      ];
      // Replayed without a loading plan's goals, a completion would be dated
      // too late, and a stored date is never replaced: it stays undated until
      // a check that has the plans.
      if (awaiting.isNotEmpty && !awaitingPlan) {
        final history = replay ??= MissionCompletionReplay(
          uses: await _readUses(language),
          sessions: sessions,
        );
        next = next.withReplayedDates(
          await _replayedDates(
            history,
            outline.toCourseLoOutline(xpToComplete: xpToComplete),
            course.id,
            awaiting,
          ),
        );
      }
      if (!next.changedSince(stored)) continue;
      // A session's goals, and the language of a saved one not filed under a
      // language, come from its plan, and a loaded plan leaves the cache
      // after an hour. Written while one reloads, the record would lose that
      // XP until the next check put it back (ADMIN-DASH-API-1W), so a lower
      // figure waits for the plans; a higher one is written.
      if (awaitingPlan && next.lowersXpOf(stored)) continue;
      await analyticsRoom.setCourseProgress(course.id, next);
      _written[course.id] = next;
    }
  }

  /// When each of [missionIds] first reached [course]'s threshold, replayed
  /// from history, one Mission at a time with a frame let through between
  /// them. A Mission whose replay finds no such moment is reported and left
  /// undated.
  Future<Map<String, DateTime>> _replayedDates(
    MissionCompletionReplay replay,
    CourseLoOutline course,
    String courseRoomId,
    List<String> missionIds,
  ) async {
    final dates = <String, DateTime>{};
    for (final missionId in missionIds) {
      await Future<void>.delayed(Duration.zero);
      final at = replay.firstReached(course, missionId);
      if (at != null) {
        dates[missionId] = at;
        continue;
      }
      // It shows as complete, so some moment of its history reached the
      // threshold; finding none means the replay and the ring disagree.
      _unreplayable.add('$courseRoomId|$missionId');
      ErrorHandler.logErrorOnce(
        key: 'course-progress-replay:$courseRoomId:$missionId',
        e: 'A complete Mission\'s replayed history never reaches its threshold',
        data: {'courseRoomId': courseRoomId, 'missionId': missionId},
        level: SentryLevel.warning,
      );
    }
    return dates;
  }

  /// Whether the plan of a session that counts hasn't loaded
  /// ([QuestsClientExtension.countedSessionActivitiesAwaitingPlan]). An
  /// activity the backend has removed never loads, so it isn't waited on.
  Future<bool> _awaitingPlan(Client client) async {
    for (final activityId in client.countedSessionActivitiesAwaitingPlan) {
      if (!await ActivityPlanRepo.instance.isConfirmedRemoved(activityId)) {
        return true;
      }
    }
    return false;
  }

  /// [course]'s outline as the course shows it, read the way the course page
  /// reads it. Null when the read fails, which is reported, while a failed
  /// read waits to be retried, or while the read is slower than
  /// [_outlineReadTimeout]: [language] is checked again once it lands.
  Future<QuestOutline?> _outlineOf(
    Room course,
    Room analyticsRoom,
    String language,
  ) async {
    final questId = course.coursePlan?.uuid;
    if (questId == null) return null;
    final retryAt = _outlineRetryAt[course.id];
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return null;
    final rules = course.courseListRules;
    // silent-ok: a course with no list it can read shows no Can-Dos
    // (client#9828), so it has no progress to write; the course page reports it.
    if (rules.problem != null) return null;
    final read = QuestRepo.outline(
      questId,
      courseRoomId: course.id,
      courseLoIds: rules.missions?.allLoIds ?? const {},
      copyRevision: rules.revision,
    );
    final QuestOutline? outline;
    final Object? error;
    try {
      final result = await read.timeout(_outlineReadTimeout);
      outline = result.result;
      error = result.error;
    } on TimeoutException {
      // silent-ok: a slow read is not a failed one. It keeps running, the
      // course is checked again once it lands, and a failure is reported then.
      unawaited(
        read.then((landed) {
          final settled = _settled(
            course.id,
            questId,
            landed.result,
            landed.error,
          );
          if (settled != null) unawaited(update(analyticsRoom, language));
        }),
      );
      return null;
    }
    return _settled(course.id, questId, outline, error)?.forRules(rules);
  }

  /// [outline] from a finished read, or null once the read's failure
  /// ([error]) is reported and [courseRoomId] waits for its retry.
  QuestOutline? _settled(
    String courseRoomId,
    String questId,
    QuestOutline? outline,
    Object? error,
  ) {
    if (outline == null) {
      _outlineFailed(
        courseRoomId,
        questId,
        error ?? MissingQuestException(),
        StackTrace.current,
      );
      return null;
    }
    _outlineRetryAt.remove(courseRoomId);
    return outline;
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
