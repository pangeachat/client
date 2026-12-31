import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/joined_objective_cache.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class QuestLoader extends ValueNotifier<AsyncState<QuestOutline>> {
  QuestLoader(super.value);

  /// Rebuilds the outline's listeners for progress they read beside it and
  /// that no notifier of its own carries: the progress saved for a course in
  /// another language.
  void notifySavedProgress() => notifyListeners();
}

/// The objective groups that should render: those with at least one activity.
/// An activity-less objective would otherwise show a header over a fixed-height
/// activity-card row that is all empty space, so it is dropped (#7114). Null
/// (still loading / no data) maps to an empty list.
///
/// The single home of "which Missions does the learner actually see": the
/// course panel's list and the info chips' activity count both read through
/// it, so a hidden Mission's activities can never be listed by one and counted
/// by the other (#7976).
List<QuestObjectiveGroup> objectiveGroupsWithActivities(
  List<QuestObjectiveGroup>? groups,
) => (groups ?? const <QuestObjectiveGroup>[])
    .where((g) => g.activities.isNotEmpty)
    .toList();

class QuestObjectivesLoader {
  final Client client;

  QuestObjectivesLoader({required this.client}) {
    // A star is awarded as room state on a session room, so the panel's star
    // numbers go stale the moment the learner earns one — the counts sat at
    // their load-time values until the page was left and re-entered (#8915).
    // Re-resolve on room sync, on the same rate-limited tick the world map
    // and the objectives list already recompute on, so the two surfaces can't
    // drift apart on the same award.
    _starsSub = client.onSync.stream
        .where((s) => s.hasRoomUpdate)
        .rateLimit(const Duration(seconds: 2))
        .listen((_) => _resolveProgression(_loadGeneration));

    // A Mission's meter fills with XP, which lives in the local analytics
    // database rather than in room state (#9420). The shared cache re-reads
    // it on construct updates and tells every live loader to re-resolve, so
    // the course page's bar moves as the learner chats or practises.
    MissionXpCache.instance
      ..ensureWired()
      ..addListener(_onXpChanged);
    _progression.addListener(_restoreOwnCourse);

    // Activity-card text is served in the resolved display language (#8577)
    // and [QuestRepo.outline] keys its cache on it — but nothing asked again
    // when that language changed, so a course surface went on showing the
    // previous language's cards until it was rebuilt from scratch (#9151).
    // The world map's `_refetchOnDisplayLanguageChange` is this same trigger
    // on these same two streams; this is its course-side counterpart.
    //
    // Both streams, because a profile write reaches exactly one of them: a
    // base- or target-language change emits on `languageStream`, and the
    // "app in target language" toggle — which changes no language but does
    // change the resolved display one — emits on `settingsUpdateStream`.
    //
    // Guarded on the controller for the same reason [QuestRepo.displayL1]
    // guards its read: a loader can be constructed before (or without) one.
    // A teacher publishing the course's own copy (content-studio) changes its
    // order, activities, notes and due dates. Re-read when this course's copy
    // revision moves, so the page, the context bar and the star totals follow
    // without a reload. The outline itself is cached, so this is a pure
    // re-transform plus a cache rebuild.
    _courseMissionsSub = client.onRoomState.stream
        .where((u) => u.state.type == PangeaEventTypes.courseMissions)
        .listen((u) => _reloadOnCourseMissionsChange(u.roomId));

    // Synapse delivers a just-created course as joined before the rest of its
    // state, so a course page opened on it — a claim link's — can load with
    // no plan id yet (#9875). Load again when the plan arrives, or when an
    // admin replaces it, whichever surface opened the loader.
    _coursePlanSub = client.onRoomState.stream
        .where((u) => u.state.type == PangeaEventTypes.coursePlan)
        .listen((u) => _reloadOnCoursePlanChange(u.roomId));

    // The progress saved for a course in another language moves when another
    // device plays it, or when its analytics room arrives after this loaded.
    // The map reads the record as the client holds it, so the page re-reads
    // it on the same event and the two keep opening on the same Can-Do.
    _savedProgressSub = client.onRoomState.stream
        .where(
          (u) =>
              u.state.type == PangeaEventTypes.courseProgress &&
              u.state.stateKey == _courseId,
        )
        .listen((_) => unawaited(_loadStoredRecord(_loadGeneration)));

    if (MatrixState.isPangeaControllerInitialized) {
      final user = MatrixState.pangeaController.userController;
      _displayLanguageSub =
          StreamGroup.merge([
            user.languageStream.stream,
            user.settingsUpdateStream.stream,
          ]).listen((_) {
            _refetchOnDisplayLanguageChange();
            // Which courses' progress counts follows the target language
            // (#9559), so a switch re-scopes even when no XP moved. A course
            // the switch leaves in another language shows its saved progress
            // from then on, and one it brings into the learner's language
            // stops showing it.
            unawaited(_loadStoredRecord(_loadGeneration));
            _resolveProgression(_loadGeneration);
          });
    }
  }

  final QuestLoader _questLoader = QuestLoader(AsyncLoading());

  /// The shared progression, published by whichever loader resolved it last
  /// and read by every live one — the "resolve once, never per surface" rule
  /// of quests.instructions.md, made literal.
  ///
  /// Session-scoped rather than per-loader because the resolution spans every
  /// joined course and every read is scoped by course id ([forCourse]), so
  /// there is no course whose numbers a second loader could get wrong. What
  /// per-loader state cost was a flicker: the course card and the context bar
  /// are one surface swapping widgets (#8866), and each new instance started
  /// at [ProgressionResolution.empty], so collapsing or expanding the course
  /// panel blanked its progress bar for the frames the fresh loader took to
  /// re-resolve what the outgoing one already knew (#8938).
  static final ValueNotifier<ProgressionResolution> _progression =
      ValueNotifier(ProgressionResolution.empty);

  /// The learner's joined-course outlines. Rebuilt on each [loadOutline] (a
  /// few quest reads), then re-resolved from on every sync tick. Kept across
  /// ticks so a tick re-runs only the pure resolve: rebuilding it there would
  /// re-request every course whose outline failed, since failures are
  /// deliberately never cached ([QuestRepo.outline]).
  final JoinedObjectiveCache _objectiveCache = JoinedObjectiveCache();

  /// Only the course this loader shows, whose progress is resolved from here
  /// until [_objectiveCache] has every joined course: the reads of the others
  /// can take many seconds more (#9864).
  final JoinedObjectiveCache _ownCourseCache = JoinedObjectiveCache();
  StreamSubscription? _starsSub;
  StreamSubscription? _displayLanguageSub;
  StreamSubscription? _courseMissionsSub;
  StreamSubscription? _coursePlanSub;
  StreamSubscription? _savedProgressSub;

  /// Ends the wait for a joined course's plan state, or for its own Can-Do
  /// list ([planArrivalWait]).
  Timer? _planArrivalTimer;

  /// The courses whose missing Can-Do list this loader has already waited
  /// for. The list is not on its way, so a retry shows the error at once.
  final Set<String> _courseListsAwaited = {};

  /// How long a joined course with no plan state shows loading before the
  /// missing-course state (#9875). The plan of a just-created course reached
  /// the app about a second after the room did; this is long enough that the
  /// missing-course state, and its "Add a course plan" for an admin, mean the
  /// plan is not coming rather than not here yet.
  static const planArrivalWait = Duration(seconds: 10);

  /// How long a course with no Can-Do list of its own waits for one to arrive
  /// in sync before it is reported and its admin asked to confirm the quest:
  /// the same wait as the plan's, since the two arrive together. Shortened by
  /// tests.
  @visibleForTesting
  static Duration courseListArrivalWait = planArrivalWait;

  /// How long an admin's page waits for the server, asked directly, to say
  /// whether a course has a Can-Do list. The app's own request limit is far
  /// longer than a page may spin (interaction-latency: a wait always ends), so
  /// past this the page keeps its retry. Shortened by tests.
  static const serverReadWait = Duration(seconds: 5);
  @visibleForTesting
  static Duration courseListServerReadWait = serverReadWait;

  /// Repeats this page's read while its cards are being translated.
  PendingTranslationReread<QuestOutline>? _translationReread;

  /// The last [loadOutline] call, kept so a display-language change can re-run
  /// exactly the read that is now stale. Null until the first load.
  _OutlineRequest? _request;

  int _loadGeneration = 0;
  bool _disposed = false;

  /// The course this loader is showing — its room id when the caller has one,
  /// matching the room-id-keyed resolution entries; the quest uuid otherwise
  /// (previews resolve nothing and fail soft). The shared resolution spans
  /// every joined course, so every progress read below scopes through it — a
  /// course panel must never show another course's star totals (#7771), and
  /// the quest uuid can't distinguish two courses built from one quest
  /// (#8087).
  String? _courseId;

  void dispose() {
    _starsSub?.cancel();
    _displayLanguageSub?.cancel();
    MissionXpCache.instance.removeListener(_onXpChanged);
    _progression.removeListener(_restoreOwnCourse);
    _courseMissionsSub?.cancel();
    _coursePlanSub?.cancel();
    _savedProgressSub?.cancel();
    _planArrivalTimer?.cancel();
    _planRecheck?.cancel();
    _translationReread?.cancel();
    _questLoader.dispose();
    // _progression is shared across loaders — never disposed with one of them.
    _disposed = true;
  }

  /// Scope the progress reads to [courseId] ahead of [loadOutline], for a
  /// surface that learns its course in `build` and so loads post-frame — the
  /// context bar when its course arrives after it mounted. [loadOutline] was
  /// the only place the scope was set, so such a surface read no course at all
  /// until its load ran and then re-published: the bar drew the empty track
  /// for its first frames although the shared [progression] already held this
  /// course (#8938).
  ///
  /// Pure state — it notifies nothing, so it is safe to call mid-build.
  void scopeToCourse(String courseId) => _courseId = courseId;

  /// The course room this loader is scoped to, when it is one.
  String? get courseId => _courseId;

  QuestLoader get questLoader => _questLoader;
  ValueNotifier<ProgressionResolution> get progression => _progression;

  /// The shared resolution for readers with no loader of their own — the
  /// analytics bar's star count (#9436).
  static ValueListenable<ProgressionResolution> get sharedProgression =>
      _progression;

  /// Publish a resolution computed elsewhere. The world map's pins manager
  /// resolves the same inputs on every sync, and it is what resolves first
  /// in a session, so publishing from there puts a star count on the
  /// analytics bar before any course page has been opened.
  ///
  /// Deferred to a microtask: the map resolves from paths that can run
  /// inside a build (a course-scoped outline set as a widget mounts), and a
  /// notifier fired there marks every listening builder dirty mid-build,
  /// which the framework rejects. A microtask runs once the build has
  /// unwound, and the pins manager's own copy stays synchronous for the map.
  static void publishProgression(ProgressionResolution value) =>
      scheduleMicrotask(() => _setShared(value));

  /// Whether [sharedProgression] holds a real resolution yet — one resolved
  /// from loaded outlines. Until then its value is the empty placeholder, so
  /// a reader shows a loading state rather than zero (#9559).
  static bool get sharedProgressionReady => _sharedProgressionReady;
  static bool _sharedProgressionReady = false;

  static void _setShared(ProgressionResolution value) {
    _sharedProgressionReady = true;
    _progression.value = value;
  }

  /// The shared resolution outlives a test, so a test that reads its starting
  /// state clears it first.
  @visibleForTesting
  static void resetSharedForTest() {
    _sharedProgressionReady = false;
    _progression.value = ProgressionResolution.empty;
  }

  void _onXpChanged() => _resolveProgression(_loadGeneration);

  /// This course's resolved quest, or null until the shared resolution lands
  /// (or when the course isn't joined) — the panel then shows no star display,
  /// per quests.instructions.md.
  QuestProgress? get _scopedQuest => progression.value.forCourse(_courseId);

  /// Whether this course's progress has resolved, so the panel knows to render
  /// the star display at all.
  bool get hasResolvedProgress => _scopedQuest != null;

  /// Whether [missionProgress] has anything to answer from: this course's
  /// resolved progress, or for a course in another language the progress
  /// last saved for it.
  bool get hasProgressToShow => hasResolvedProgress || _storedRecord != null;

  /// This course's progress is on its way (#9559): a joined course in the
  /// learner's language whose resolution hasn't landed, whose language's XP
  /// is still being read (start-up, a language switch), or whose resolution
  /// was taken while the plan of a session it counts was still loading
  /// (#9606). Its circles and Mission header shimmer meanwhile rather than
  /// show a meter that is about to jump. False for a preview or a course in
  /// another language, which show no progress at all.
  ///
  /// Never stuck: once this course's rebuild has finished, a course the
  /// resolution left out (its outline failed, it wasn't joined in time)
  /// shows its empty meter rather than shimmering on, and a plan whose read
  /// fails stops being waited for.
  bool get progressLoading {
    final courseId = _courseId;
    final room = courseId == null ? null : client.getRoomById(courseId);
    if (room == null ||
        room.membership != Membership.join ||
        !CourseLanguageScope.courseInTargetLanguage(room)) {
      return false;
    }
    if (MissionXpCache.instance.loading) return true;
    if (_scopedQuest == null) return !_rebuildSettled;
    // Until this loader resolves, the resolution it shows came from another
    // loader or the map (the card and the context bar swap loaders, #8938),
    // so the plans are asked directly.
    return _plansAwaited ?? _countedPlanLoading;
  }

  /// This load's joined-course rebuild has finished, whatever it found.
  bool _rebuildSettled = false;

  /// Whether this loader's last resolution was taken while a plan this course
  /// counts was still loading ([_countedPlanLoading]): it lacks that plan's
  /// XP. Set with each resolution it publishes, so the shimmer ends with the
  /// publish that carries the XP. Null until this load's first.
  bool? _plansAwaited;

  /// A plan this course's rings count is on its way: a session of one of
  /// its activities — or, with a course Can-Do list, of any member of their
  /// families — whose plan read is queued or in flight. A session's goals
  /// come from its plan, and so does whether one saved before saves were
  /// filed by language counts at all, so a ring drawn without it grows once
  /// it lands.
  bool get _countedPlanLoading {
    final loading = client.countedSessionActivitiesLoadingPlan;
    return loading.isNotEmpty &&
        filteredObjectiveGroups.any(
          (group) =>
              group.activities.any((a) => loading.contains(a.activityId)) ||
              group.credit.family.keys.any(loading.contains),
        );
  }

  /// Re-checks a plan wait while it lasts ([_recheckPlans]).
  Timer? _planRecheck;

  /// The "Up next" Mission — the shared resolver's anchor — or null when there
  /// is no next step: before the resolution lands, and once every Mission in
  /// the course is satisfied (#8997). No Mission wears the label then.
  String? get anchorMissionId => _scopedQuest?.anchorMissionId;

  /// The Mission the course page opens on (#9437): the anchor's group — or,
  /// without this course's progress (still loading, or a course in another
  /// language), the Mission the class is on, else the first, so a cold open
  /// still shows the plan rather than nothing. Null once the course is
  /// complete ([isCourseComplete]) or when the plan has nothing to show.
  QuestObjectiveGroup? get currentObjectiveGroup {
    final groups = filteredObjectiveGroups;
    if (groups.isEmpty) return null;
    final anchor = anchorMissionId;
    if (anchor == null) {
      if (hasResolvedProgress) return null;
      // The map reads the same rule from the same saved record
      // ([CourseMapContext.selectedMissionIn]), so the two agree.
      final opening = CourseLoOutline.openingIndexWithoutProgress(
        [for (final group in groups) group.pacing?.dueAt],
        DateTime.now(),
        completed: _savedCompletion(groups),
      );
      return opening == null ? null : groups[opening];
    }
    for (final group in groups) {
      if (group.objective.id == anchor) return group;
    }
    return groups.first;
  }

  /// Every Mission with an activity is complete — the course page shows its
  /// finished state instead of a current Mission (#9437).
  bool get isCourseComplete {
    final groups = filteredObjectiveGroups;
    if (groups.isEmpty) return false;
    if (hasResolvedProgress) return anchorMissionId == null;
    // A course in another language: finished when its saved progress leaves
    // every Mission complete.
    return _savedCompletion(groups)?.every((done) => done) ?? false;
  }

  /// Whether the saved progress leaves each of [groups] complete, in order.
  /// Null without a saved record.
  List<bool>? _savedCompletion(List<QuestObjectiveGroup> groups) =>
      _storedRecord == null
      ? null
      : [
          for (final group in groups)
            _storedProgress(group.objective.id)?.satisfied ?? false,
        ];

  /// The current Mission's XP meter, or null before it resolves.
  MissionProgress? get currentObjectiveProgress => _scopedQuest?.anchorProgress;

  int get objectiveCount => filteredObjectiveGroups.length;

  /// The rendered group for [missionId], or null when it is null or the plan
  /// no longer lists it — the course page then falls back to the current one.
  QuestObjectiveGroup? objectiveGroup(String? missionId) {
    if (missionId == null) return null;
    for (final group in filteredObjectiveGroups) {
      if (group.objective.id == missionId) return group;
    }
    return null;
  }

  /// The next-Mission gradient (0..[kBandCeiling]) for an activity satisfying
  /// [missionRefs], scoped to THIS course — the relevance band the course
  /// page's Activities row ranks toward. Deliberately not the shared
  /// resolution's cross-quest sum: a course surface reads only its own course's
  /// progress (#7771). 0 until the resolution lands, so ranking degrades to
  /// plain live-session order rather than to a wall.
  double missionGradient(Set<String> missionRefs) =>
      (_scopedQuest?.missionGradient(missionRefs) ?? 0).clamp(
        0.0,
        kBandCeiling,
      );

  /// This course's rollup for [missionId]. Null means "not resolved", never
  /// "zero" — the caller renders no star display rather than a false 0.
  MissionProgress? missionProgress(String missionId) =>
      _scopedQuest?.rollup[missionId] ?? _storedProgress(missionId);

  /// A course in another language than the learner's current one shows the
  /// progress last saved for it, read from that language's analytics room, so
  /// its page needs no language switch to show progress. Null in the
  /// learner's language, and until the record is read.
  CourseProgressEvent? _storedRecord;

  /// The learner's stars in that language, read with [_storedRecord].
  CanDoStars? _storedStars;

  MissionProgress? _storedProgress(String missionId) {
    final record = _storedRecord;
    final entry = record?.canDos[missionId];
    if (record == null || entry == null) return null;
    final courseId = _courseId;
    final course = courseId == null ? null : client.getRoomById(courseId);
    return MissionProgress(
      breakdown: entry.breakdown,
      recordedBest: entry.bestXpIn(record.xpToComplete),
      recordedStars: _storedStars?.starsOf(missionId) ?? 0,
      // What the course asks for now, not what it asked when the record was
      // saved: a teacher's new number decides completion again.
      threshold: course?.xpToCompleteMission ?? record.xpToComplete,
      saved: true,
    );
  }

  Future<void> _loadStoredRecord(int loadGen) async {
    _storedRecord = null;
    _storedStars = null;
    final courseId = _courseId;
    final course = courseId == null ? null : client.getRoomById(courseId);
    if (courseId == null ||
        course == null ||
        course.membership != Membership.join ||
        CourseLanguageScope.courseInTargetLanguage(course)) {
      return;
    }
    final language = CourseLanguageScope.courseLanguage(course);
    if (language == null) return;
    final analyticsRoom = client.ownAnalyticsRoomLocal(lang: language);
    if (analyticsRoom == null) return;
    if (analyticsRoom.partial) {
      try {
        await analyticsRoom.postLoad();
      } catch (e, s) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'analyticsRoomId': analyticsRoom.id},
          level: SentryLevel.warning,
        );
        return;
      }
    }
    if (_disposed || loadGen != _loadGeneration) return;
    _storedRecord = analyticsRoom.courseProgress(courseId);
    _storedStars = analyticsRoom.canDoStars;
    _questLoader.notifySavedProgress();
  }

  List<QuestObjectiveGroup> get filteredObjectiveGroups =>
      switch (_questLoader.value) {
        AsyncLoaded(value: final outline) => objectiveGroupsWithActivities(
          outline.groups,
        ),
        _ => const [],
      };

  /// Re-resolve the shared progression from the cached outlines and the
  /// learner's current XP — the SAME inputs and resolver the world map uses,
  /// so the numbers can never disagree (quests.instructions.md). Pure and
  /// cheap: no network, no reads beyond room state the client already holds
  /// and the XP maps the shared cache keeps current.
  ///
  /// Before the first rebuild lands it publishes only this loader's course,
  /// added to what is already shared: [sharedProgressionReady] stays false, so
  /// a count across courses waits for all of them.
  void _resolveProgression(int loadGen) {
    final allCourses = _objectiveCache.outlines.isNotEmpty;
    if (_disposed || (!allCourses && _ownCourseCache.outlines.isEmpty)) return;
    final resolution = allCourses
        ? client.progressionOver(_objectiveCache.outlines)
        : _sharedWithOwnCourse();
    if (loadGen != _loadGeneration) return;
    // Checked after the resolution, whose reads are what start reloading a
    // plan that has just expired from the cache.
    final plansAwaited = _countedPlanLoading;
    _plansAwaited = plansAwaited;
    if (plansAwaited) _recheckPlans();
    if (allCourses) {
      _setShared(resolution);
    } else {
      _progression.value = resolution;
    }
  }

  /// The shared resolution taken again with this loader's own course in it.
  /// Over all of its courses, not only this one: each Can-Do's total is over
  /// every course the learner is in.
  ProgressionResolution _sharedWithOwnCourse() {
    final own = _ownCourseCache.outlines.single;
    return client.progressionOver([
      for (final course in _progression.value.totals.courses)
        if (course.courseId != own.courseId) course,
      own,
    ]);
  }

  /// Puts this loader's course back when another publisher left it out: the
  /// map resolves without a course whose read failed for it, which took an
  /// open course's progress back to loading (#9864). Resolved from current XP,
  /// and only while this loader lives, so no old figure outlasts the page.
  void _restoreOwnCourse() {
    final courseId = _courseId;
    if (_disposed ||
        courseId == null ||
        _ownCourseCache.outlines.firstOrNull?.courseId != courseId ||
        _progression.value.forCourse(courseId) != null ||
        client.getRoomById(courseId)?.membership != Membership.join) {
      return;
    }
    final resolution = _sharedWithOwnCourse();
    // Out of the learner's language: left out on purpose.
    if (resolution.forCourse(courseId) == null) return;
    _progression.value = resolution;
  }

  /// While a plan this course counts is loading, checks every
  /// [_planRecheckInterval] and re-resolves once none is (#9606). A read that
  /// fails or is dropped notifies no listener, so the loader looks rather
  /// than waits for a notice that may never come.
  void _recheckPlans() {
    _planRecheck ??= Timer.periodic(_planRecheckInterval, (timer) {
      if (_countedPlanLoading) return;
      timer.cancel();
      _planRecheck = null;
      _resolveProgression(_loadGeneration);
    });
  }

  static const _planRecheckInterval = Duration(milliseconds: 250);

  /// Re-read the outline when the resolved display language no longer matches
  /// the one the current outline was read in (#9151).
  ///
  /// Compares rather than firing on every event: `settingsUpdateStream` emits
  /// for every profile write — CEFR level, voice, tooltips — and only a change
  /// to the resolved display language invalidates what is loaded. No
  /// `forceRefresh`: [QuestRepo.outline] already keys on the language, so the
  /// new one misses the cache on its own, and forcing would also bypass the
  /// persisted removed-quest verdict this has no reason to re-ask.
  ///
  /// A null [_OutlineRequest.questId] is a surface with no quest to show (a
  /// preview with no plan) — there is nothing to re-read, and re-running the
  /// previous course's load would show the wrong course.
  void _refetchOnDisplayLanguageChange() {
    final request = _request;
    if (request == null ||
        request.questId == null ||
        request.displayL1 == QuestRepo.displayL1) {
      return;
    }
    loadOutline(
      request.questId,
      courseRoomId: request.courseRoomId,
      previewRules: request.previewRules,
      previewRoomId: request.previewRoomId,
    );
  }

  /// Runs the last [loadOutline] again: the retry of a failed load.
  void retryLoad() {
    final request = _request;
    if (_disposed || request == null) return;
    loadOutline(
      request.questId,
      courseRoomId: request.courseRoomId,
      previewRules: request.previewRules,
      previewRoomId: request.previewRoomId,
    );
  }

  /// Re-read when [roomId] is this loader's course and its list is no longer
  /// the one the shown outline was built with: a new revision, or a list
  /// that arrived, became readable or became damaged.
  void _reloadOnCourseMissionsChange(String roomId) {
    final request = _request;
    if (_disposed ||
        request == null ||
        request.questId == null ||
        request.courseRoomId != roomId) {
      return;
    }
    final room = client.getRoomById(roomId);
    if (room == null) return;
    final rules = room.courseListRules;
    if (rules.revision == request.copyRevision &&
        rules.problem == request.copyProblem) {
      return;
    }
    loadOutline(request.questId, courseRoomId: roomId);
  }

  /// Re-read when [roomId] is this loader's course and its plan id is no
  /// longer the one the shown outline was read for. A removed plan (no id)
  /// reloads nothing: what is shown stays until the page is reopened.
  void _reloadOnCoursePlanChange(String roomId) {
    final request = _request;
    if (_disposed || request == null || request.courseRoomId != roomId) {
      return;
    }
    final questId = client.getRoomById(roomId)?.coursePlan?.uuid;
    if (questId == null || questId == request.questId) return;
    loadOutline(questId, courseRoomId: roomId);
  }

  /// A joined course whose plan state has not arrived: loading while it may
  /// still be on its way, then the missing-course state, reported — a joined
  /// course with no plan is broken state, and nothing else would say so.
  void _awaitCoursePlan(String courseRoomId, int loadGen) {
    _updateQuest(AsyncLoading(), loadGen);
    _planArrivalTimer = Timer(planArrivalWait, () {
      _planArrivalTimer = null;
      if (_disposed || loadGen != _loadGeneration) return;
      _rebuildSettled = true;
      _updateQuest(AsyncError(MissingQuestException()), loadGen);
      ErrorHandler.logErrorOnce(
        key: 'course-plan-not-arrived:$courseRoomId',
        e: CoursePlanNotArrivedException(planArrivalWait),
        data: {'course_room_id': courseRoomId},
      );
    });
  }

  /// A course with no Can-Do list of its own that the app can read shows none,
  /// never its quest's (client#9828). A joined course's missing list may
  /// still be on its way in sync, as a plan can be ([_awaitCoursePlan]), so
  /// the page loads for up to [courseListArrivalWait] the first time; its
  /// arrival reloads the page ([_reloadOnCourseMissionsChange]). A list the
  /// app cannot read, a preview's, and a list already waited for show at
  /// once ([_settleUnreadableCourseList]).
  void _onUnreadableCourseList(
    CourseListUnreadableException error, {
    required Room? joinedCourse,
    required int loadGen,
  }) {
    if (joinedCourse == null ||
        error.problem != CourseListProblem.missing ||
        _courseListsAwaited.contains(joinedCourse.id)) {
      unawaited(_settleUnreadableCourseList(error, joinedCourse, loadGen));
      return;
    }
    _planArrivalTimer = Timer(courseListArrivalWait, () {
      _planArrivalTimer = null;
      _courseListsAwaited.add(joinedCourse.id);
      unawaited(_settleUnreadableCourseList(error, joinedCourse, loadGen));
    });
  }

  /// Reports [error] and shows it. Only a list the server says is absent
  /// ([CourseListOnServer.absent]) goes further: its admin is asked to
  /// confirm the course's quest, which builds the list (Will,
  /// pangeachat/.github#1130), and a quest the CMS no longer has shows the
  /// missing-course state, whose "Add a course plan" sets another. A list
  /// that exists, readable here or not, is never offered a rebuild, and
  /// anything not confirmed keeps the retry (client#10346). The app never
  /// writes the list without the admin.
  Future<void> _settleUnreadableCourseList(
    CourseListUnreadableException error,
    Room? joinedCourse,
    int loadGen,
  ) async {
    if (_disposed || loadGen != _loadGeneration) return;
    void report(CourseListUnreadableException shown) =>
        ErrorHandler.logErrorOnce(
          key: shown.reportKey,
          e: shown,
          s: StackTrace.current,
          data: const {},
        );
    _rebuildSettled = true;
    if (joinedCourse == null ||
        !joinedCourse.isRoomAdmin ||
        error.problem != CourseListProblem.missing) {
      report(error);
      _updateQuest(AsyncError(error), loadGen);
      return;
    }
    // The admin's page keeps loading while it makes sure.
    _updateQuest(AsyncLoading(), loadGen);
    final onServer = await joinedCourse.courseListOnServer(
      wait: courseListServerReadWait,
    );
    if (_disposed || loadGen != _loadGeneration) return;
    switch (onServer) {
      case CourseListOnServer.absent:
        break;
      case CourseListOnServer.present:
        // The sync missed it; its arrival reloads the page.
        ErrorHandler.logErrorOnce(
          key: 'course-list-not-synced:${joinedCourse.id}',
          e: const CourseListNotSyncedException(),
          s: StackTrace.current,
          data: {'room_id': joinedCourse.id},
        );
        _updateQuest(AsyncError(error), loadGen);
        return;
      case CourseListOnServer.emptied:
        final emptied = error.asEmptiedOnServer;
        report(emptied);
        _updateQuest(AsyncError(emptied), loadGen);
        return;
      case CourseListOnServer.unknown:
        // The failed ask was reported where it failed.
        report(error);
        _updateQuest(AsyncError(error), loadGen);
        return;
    }
    report(error);
    final quest = await QuestRepo.quest(error.questId);
    if (_disposed || loadGen != _loadGeneration) return;
    switch (quest) {
      case ValueResult(:final value):
        _updateQuest(AsyncError(error.withQuestToConfirm(value)), loadGen);
      case ErrorResult(error: MissingQuestException()):
        _updateQuest(AsyncError(MissingQuestException()), loadGen);
      case ErrorResult():
        // The repo reported it; the retry asks again.
        _updateQuest(AsyncError(error), loadGen);
    }
  }

  /// Reports a quest that loaded with no activities to show, once per quest
  /// per session: nothing else says how often a course opens on an empty plan
  /// (#9902). True when this call sent the report.
  @visibleForTesting
  static Future<bool> reportEmptyQuest(String questId, {String? courseRoomId}) {
    return ErrorHandler.logErrorOnce(
      key: 'quest-plan-empty:$questId',
      e: EmptyQuestException(),
      s: StackTrace.current,
      data: {'quest_id': questId, 'course_room_id': courseRoomId},
      level: SentryLevel.warning,
    );
  }

  void _updateQuest(AsyncState<QuestOutline> value, int loadGen) {
    if (!_disposed && loadGen == _loadGeneration) {
      _questLoader.value = value;
    }
  }

  /// Shows [listing] as [rules] has it, its cards marked as being translated
  /// only while the re-reads go on.
  void _showListing(QuestOutline listing, CourseListRules rules, int loadGen) {
    final shown = listing.forRules(rules);
    _updateQuest(
      AsyncLoaded(
        _translationReread?.isActive ?? false ? shown.markTranslating() : shown,
      ),
      loadGen,
    );
  }

  /// [courseRoomId] is the joined course room, passed by callers that have
  /// one: the outline is shown as that course shows it
  /// ([QuestOutlineForCourse.forCourse]: its own list, and never the quest's
  /// when it has none it can read), and it lets the read include the quest
  /// owner's private activities (membership is verified server-side, so
  /// passing it for a non-member is harmless). Without one, [previewRules] is
  /// the list of a course the learner has not joined, as its room preview
  /// returns it (client#9848), and [previewRoomId] that course's room; with
  /// neither (a plan picked in "Start my own") it is the shared quest with the
  /// plan's selections. Applied as a pure copy so the shared quest-outline
  /// cache is untouched.
  Future<void> loadOutline(
    String? questId, {
    String? courseRoomId,
    CourseListRules? previewRules,
    String? previewRoomId,
  }) async {
    if (_disposed) return;

    _loadGeneration++;
    final loadGen = _loadGeneration;
    _planArrivalTimer?.cancel();
    _planArrivalTimer = null;
    _translationReread?.cancel();
    _courseId = courseRoomId ?? questId;
    _rebuildSettled = false;
    _plansAwaited = null;
    unawaited(_loadStoredRecord(loadGen));
    final rules = courseRoomId == null
        ? previewRules ?? CourseListRules.none
        : client.getRoomById(courseRoomId)?.courseListRules ??
              CourseListRules.none;
    _request = _OutlineRequest(
      questId: questId,
      courseRoomId: courseRoomId,
      previewRules: previewRules,
      previewRoomId: previewRoomId,
      displayL1: QuestRepo.displayL1,
      copyRevision: rules.revision,
      copyProblem: rules.problem,
    );

    // world_v2 → v3: the course space's coursePlan.uuid (or the previewed
    // plan's uuid) points at a quest-plans id. The outline (Missions + their
    // activities) comes from the v3 quest read layer; the v1
    // course-plans/topics fan-out is retired.
    if (questId == null) {
      final room = courseRoomId == null
          ? null
          : client.getRoomById(courseRoomId);
      if (room != null && room.membership == Membership.join) {
        _awaitCoursePlan(room.id, loadGen);
      } else {
        _updateQuest(AsyncError(MissingQuestException()), loadGen);
      }
      return;
    }

    if (rules.problem case final problem?) {
      _updateQuest(AsyncLoading(), loadGen);
      final course = courseRoomId == null
          ? null
          : client.getRoomById(courseRoomId);
      _onUnreadableCourseList(
        CourseListUnreadableException(
          problem: problem,
          roomId: courseRoomId ?? previewRoomId,
          questId: questId,
        ),
        joinedCourse: course?.membership == Membership.join ? course : null,
        loadGen: loadGen,
      );
      return;
    }
    final courseLoIds = rules.missions?.allLoIds ?? const <String>{};
    // A memoized outline is seated in this call, so a widget that loads from
    // `initState` draws it on its first frame: the course card and its
    // collapsed bar each mount a loader over the course the other just read,
    // and one loading frame between them blinked the Can-Do circles (#10221).
    final cached = QuestRepo.cachedOutline(
      questId,
      courseRoomId: courseRoomId,
      courseLoIds: courseLoIds,
      copyRevision: rules.revision,
      activityIds: rules.activityIds,
    );
    if (cached == null) _updateQuest(AsyncLoading(), loadGen);
    final outlineResult =
        cached ??
        await QuestRepo.outline(
          questId,
          courseRoomId: courseRoomId,
          courseLoIds: courseLoIds,
          copyRevision: rules.revision,
          activityIds: rules.activityIds,
        );
    final listing = outlineResult.result;
    final outline = listing?.forRules(rules);

    // A slow read of a course this loader has since left must not replace what
    // it holds for the one it shows now.
    if (_disposed || loadGen != _loadGeneration) return;

    if (listing == null || outline == null) {
      _rebuildSettled = true;
      _updateQuest(
        AsyncError(outlineResult.error ?? MissingQuestException()),
        loadGen,
      );
      return;
    }

    if (objectiveGroupsWithActivities(outline.groups).isEmpty) {
      reportEmptyQuest(questId, courseRoomId: courseRoomId);
    }
    _translationReread = PendingTranslationReread(
      read: () => QuestRepo.rereadOutline(
        questId,
        courseRoomId: courseRoomId,
        courseLoIds: courseLoIds,
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      ),
      pendingCount: (listing) => listing.translationsPending,
      onRead: (listing) => _showListing(listing, rules, loadGen),
    )..follow(listing);
    _showListing(listing, rules, loadGen);

    try {
      if (courseRoomId != null) {
        await _ownCourseCache.rebuildFromJoinedCourses(
          client,
          onlyRoomId: courseRoomId,
          onError: reportCourseOutlineFailure,
        );
        _resolveProgression(loadGen);
      }
      await _objectiveCache.rebuildFromJoinedCourses(
        client,
        // The SAME reporter the world map's rebuild passes — one throttle
        // key, one severity rule, so this path and the map's can't disagree
        // about a failure only one of them will end up reporting (#8470).
        onError: reportCourseOutlineFailure,
      );
    } finally {
      if (loadGen == _loadGeneration) _rebuildSettled = true;
    }
    _resolveProgression(loadGen);
  }
}

/// A joined course room still had no `pangea.course_plan` state
/// [QuestObjectivesLoader.planArrivalWait] after its page asked for it, so
/// the page shows the missing-course state (#9875).
class CoursePlanNotArrivedException implements Exception {
  const CoursePlanNotArrivedException(this.waited);

  final Duration waited;

  @override
  String toString() =>
      'CoursePlanNotArrivedException: joined course has no course plan state '
      'after ${waited.inSeconds}s';
}

/// The arguments of one [QuestObjectivesLoader.loadOutline], with the display
/// language it resolved under — what a profile change is compared against
/// before the outline is re-read (#9151).
class _OutlineRequest {
  const _OutlineRequest({
    required this.questId,
    required this.courseRoomId,
    required this.previewRules,
    required this.previewRoomId,
    required this.displayL1,
    required this.copyRevision,
    required this.copyProblem,
  });

  final String? questId;
  final String? courseRoomId;

  /// A preview's list, read again with it after a language change.
  final CourseListRules? previewRules;
  final String? previewRoomId;
  final String displayL1;

  /// The course Can-Do list's revision the outline was built with (0 = none).
  final int copyRevision;

  /// Why the course had no list the app could read, when it had none.
  final CourseListProblem? copyProblem;
}

/// How many times [courseScopedOutline] tries its read, the first try included.
const int courseScopedOutlineAttempts = 3;

/// How long [courseScopedOutline] waits in all, its pauses included. A wait
/// past 10 seconds must say what is happening and offer a way to leave
/// (interaction-latency doc), so a read that never answers ends before that.
/// The saves after a slow read that succeeds can still take the dialog past
/// 10 seconds; they have no limit of their own.
const Duration courseScopedOutlineWait = Duration(seconds: 8);

/// The pause before [courseScopedOutline] tries again after a failure. Each
/// later pause is twice as long.
const Duration courseScopedOutlineRetryDelay = Duration(seconds: 1);

/// [questId]'s outline as course [courseRoomId] shows it to its members, for
/// saving the course's own Can-Do list. Read through the course-scoped listing
/// ([QuestRepo.outline] with [courseRoomId]), which also returns the quest
/// owner's private activities to a joined member, so the list names exactly
/// the activities the course page shows, and every one of [activityIds].
///
/// A course must not be left without its own list, so a failed read is tried
/// again after [retryDelay], up to [attempts] tries, when another try can
/// succeed ([_retryCanFix]). All of it ends within [wait]. A read still running
/// then is not dropped: [QuestRepo.outline] shares it, so the next call picks
/// up its answer instead of sending another, and no new try starts. Returns
/// the last failure, or the timeout when no try has failed yet.
/// [QuestRepo.outline] reports each failed request; this reports nothing.
Future<Result<QuestOutline>> courseScopedOutline(
  String questId,
  String courseRoomId, {
  Set<String> activityIds = const {},
  int attempts = courseScopedOutlineAttempts,
  Duration wait = courseScopedOutlineWait,
  Duration retryDelay = courseScopedOutlineRetryDelay,
}) async {
  ErrorResult? lastFailure;
  var outOfTime = false;

  Future<Result<QuestOutline>> tries() async {
    var delay = retryDelay;
    for (var attempt = 1; ; attempt++) {
      try {
        final result = await QuestRepo.outline(
          questId,
          courseRoomId: courseRoomId,
          activityIds: activityIds,
        );
        lastFailure = result.asError;
        if (lastFailure == null) return result;
      } catch (e, s) {
        // [QuestRepo.outline] returns its failures. One that throws is a failed
        // read all the same.
        lastFailure = ErrorResult(e, s);
      }
      final failure = lastFailure!;
      if (attempt >= attempts || !_retryCanFix(failure.error)) return failure;
      await Future.delayed(delay);
      // The caller already has its answer: start no read it would not wait
      // for.
      if (outOfTime) return failure;
      delay *= 2;
    }
  }

  try {
    return await tries().timeoutNamed(
      wait,
      'course-scoped outline: course Can-Do list',
    );
  } on TimeoutException catch (e, s) {
    outOfTime = true;
    return lastFailure ?? Result<QuestOutline>.error(e, s);
  }
}

/// Whether another try of a failed read can succeed: the read got no answer
/// (none in time, or no connection) or the server failed. A quest the CMS
/// says is gone stays gone, a request the server refused is refused again,
/// and a throttle's pause lasts longer than [courseScopedOutline] waits.
bool _retryCanFix(Object error) =>
    PangeaHttpException.gotNoAnswer(error) ||
    (PangeaHttpException.statusCodeOf(error) ?? 0) >= 500;
