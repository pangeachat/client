import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/repo/quest_plans_repo.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/course_access_filter.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/course_search_controller.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

class PublicCourseSearchController
    extends CourseSearchController<PublicCoursesChunk> {
  final Client client;
  PublicCourseSearchController({required this.client})
    : super(getCourseName: (p) => p.room.name ?? '');

  final ValueNotifier<CourseAccessFilter> accessFilter = ValueNotifier(
    CourseAccessFilter.all,
  );

  String? _nextBatch;
  final List<PublicCoursesChunk> _resultsCache = [];
  final Map<String, CoursePlanModel> _coursePlans = {};

  /// How many courses one load should try to add before it stops.
  static const int _pageTarget = 5;

  /// Safety bound on network round trips per load. This is a guard against a
  /// pathological catalog, not the stopping condition — stopping on a batch
  /// count is what made "load more" give up while courses were still available
  /// (#7542).
  static const int _maxBatchesPerLoad = 10;

  /// Get a sorted list of cached courses that:
  /// 1) Are not already in the list of visible courses
  /// 2) Are not a course that the user is already in
  /// 3) Have a resolved plan, so a card can be rendered for them
  /// 4) Match the access filter
  /// 5) Match the level filter
  ///
  /// The name search is not applied here. It narrows what is shown
  /// ([filteredCourses]), never what is loaded: a course kept out of the
  /// loaded list for not matching was lost when the search closed, with
  /// nothing left to load.
  List<PublicCoursesChunk> get _coursesToAdd {
    final courses = List<PublicCoursesChunk>.from(_resultsCache);

    // filter out already visible courses
    final invisibleCourses = courses.where(
      (c) => !loadedCourses.any((v) => v.room.roomId == c.room.roomId),
    );

    // filter out joined courses
    final unjoinedCourses = invisibleCourses.where(
      (c) => !client.rooms.any(
        (r) => r.id == c.room.roomId && r.membership == Membership.join,
      ),
    );

    // Which rooms are courses, and which language they are in, belongs to the
    // catalog endpoint, which filters before it paginates
    // (public-courses.instructions.md in synapse-pangea-chat). The only reason
    // a returned course is dropped here is that its plan did not resolve — it
    // is gone, or it carries no missions, which is the same thing to a learner:
    // there is nothing to render a card for and nothing behind the card to open
    // (#9088). See course-preview.instructions.md.
    final renderableCourses = unjoinedCourses.where(
      (c) => _coursePlans[c.courseId] != null,
    );

    final accessibleCourses = renderableCourses.where(
      accessFilter.value.includes,
    );

    // The catalog does not filter by level either, so the level narrows the
    // fetched pages the same way, from each course's resolved plan.
    final level = levelFilter.value;
    final levelCourses = level == null
        ? accessibleCourses
        : accessibleCourses.where(
            (c) => _coursePlans[c.courseId]?.cefrLevel == level,
          );

    // sort by
    // 1) number of participants
    // 2) join rule (public > knock)
    final filtered = levelCourses.toList();
    filtered.sort((a, b) {
      final participantsDiff =
          b.room.numJoinedMembers - a.room.numJoinedMembers;
      if (participantsDiff != 0) return participantsDiff;

      if (a.room.joinRule == JoinRules.public.name &&
          b.room.joinRule == JoinRules.knock.name) {
        return -1;
      } else if (a.room.joinRule == JoinRules.knock.name &&
          b.room.joinRule == JoinRules.public.name) {
        return 1;
      }
      return 0;
    });

    return filtered;
  }

  void setAccessFilter(CourseAccessFilter filter) {
    if (accessFilter.value == filter) return;
    accessFilter.value = filter;
    reload();
  }

  @override
  bool get emptyResultIsUnexpected =>
      super.emptyResultIsUnexpected &&
      accessFilter.value == CourseAccessFilter.all;

  @override
  bool get levelAloneNarrows =>
      super.levelAloneNarrows && accessFilter.value == CourseAccessFilter.all;

  @override
  void disposeCourseSearch() {
    accessFilter.dispose();
    super.disposeCourseSearch();
  }

  @override
  void reset() {
    _nextBatch = null;
    _coursePlans.clear();
    _resultsCache.clear();
  }

  @override
  AddCourseTileContent courseToTileContent(PublicCoursesChunk course) =>
      PreviewAddCourseTileContent(course);

  @override
  void onSelect(PublicCoursesChunk course, BuildContext context) {
    final lang = targetLanguageFilter.value?.langCode;
    context.go(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.browse,
        previewRoomId: course.room.roomId,
        accessFilter: accessFilter.value,
        levelFilter: levelFilter.value,
        allLevelsFilter: levelFilter.value == null,
        initialLanguageFilter: lang,
        allLanguagesFilter: lang == null,
      ),
    );
  }

  @override
  void onNotFound(BuildContext context) {
    // world_v2: open the start-my-own list as an `addcourse:own/<lang>` (or
    // `addcourse:own/all` with no language filter) left panel over the map —
    // the language/showAll choice folded into the token param instead of a
    // loose `?lang=`/`?showAll=` query (routing.instructions.md).
    final targetLanguage = targetLanguageFilter.value?.langCode;
    context.go(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.own,
        initialLanguageFilter: targetLanguage,
        allLanguagesFilter: targetLanguage == null,
      ),
    );
  }

  @override
  Future<void> fetchAndAppend(int generation) async {
    // Progress is the courses this load added that the name search shows as
    // it stands now, so a load under a search keeps fetching until it adds a
    // page of matches, and text typed while it runs cannot make the courses
    // loaded before it count against it. Measured before anything is shown, so
    // courses surfaced from the cache count as progress for this load rather
    // than triggering further round trips for results the user can already
    // see.
    final int startingCount = loadedCourses.length;
    int shownByThisLoad() =>
        loadedCourses.skip(startingCount).where(matchesSearch).length;

    // First, get any courses from the cache that should be visible and show
    setLoadedCourses([...loadedCourses, ..._coursesToAdd]);
    setFilteredCourses(AsyncLoaded(filteredCourses));

    int batches = 0;
    while (loadGeneration == generation &&
        loadingMore.value &&
        !fullyLoaded &&
        batches < _maxBatchesPerLoad &&
        shownByThisLoad() < _pageTarget) {
      final error = await _loadNextBatch(generation);
      if (disposed || loadGeneration != generation) return;
      // A failed request ends the load. Publishing the unchanged list would
      // start another load whenever it is empty (setFilteredCourses), which
      // retries the failing server as fast as it answers (#9704). The error
      // is shown whenever no course is: loaded courses a name search hides
      // would otherwise leave an empty list with nothing said.
      if (error != null) {
        if (filteredCourses.isEmpty) setFilteredCourses(AsyncError(error));
        return;
      }
      setLoadedCourses([...loadedCourses, ..._coursesToAdd]);
      setFilteredCourses(AsyncLoaded(filteredCourses));
      batches++;
    }
  }

  /// Load and cache the next 10 public courses and course plans if applicable.
  /// Returns the error when a request failed.
  Future<Object?> _loadNextBatch(int generation) async {
    if (fullyLoaded) return null;
    final coursesResult = await _requestPublicCourses();
    // A filter change while a request was in flight cleared the cache and
    // restarted paging. This batch answers the old filters, and its cursor
    // would make the new load skip pages.
    if (disposed || loadGeneration != generation) return null;
    if (coursesResult.isError) return coursesResult.error;

    final coursesResp = coursesResult.result!;
    for (final course in coursesResp.courses) {
      if (!_resultsCache.any((c) => c.room.roomId == course.room.roomId)) {
        _resultsCache.add(course);
      }
    }

    final undiscoveredCourseIds = coursesResp.courses
        .where((c) => !_coursePlans.containsKey(c.courseId))
        .map((c) => c.courseId)
        .toSet()
        .toList();

    final coursePlansResult = await _requestCoursePlans(undiscoveredCourseIds);
    if (disposed || loadGeneration != generation) return null;
    if (coursePlansResult.isError) return coursePlansResult.error;

    final searchResult = coursePlansResult.result!;
    for (final entry in searchResult.entries) {
      _coursePlans[entry.key] = entry.value;
    }

    // The page counts as read only now that its plans resolved. Moved on
    // earlier, a failed plans request left the page's courses with no card and
    // no way to ask again, and on the last page nothing left to load at all.
    _nextBatch = coursesResp.nextBatch;
    if (_nextBatch == null) {
      setFullyLoaded(true);
    }
    return null;
  }

  Future<Result<PublicCoursesResponse>> _requestPublicCourses() async {
    try {
      final targetLanguage = targetLanguageFilter.value?.langCodeShort;
      final resp = await client.requestPublicCourses(
        since: _nextBatch,
        targetLanguage: targetLanguage?.isNotEmpty == true
            ? targetLanguage
            : null,
      );
      return Result.value(resp);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'nextBatch': _nextBatch});
      return Result.error(e);
    }
  }

  Future<Result<Map<String, CoursePlanModel>>> _requestCoursePlans(
    List<String> courseIds,
  ) async {
    try {
      // world_v2: resolve the page's public-course ids from the v3 quest-plans
      // layer in one request. requireMissions is passed rather than inherited:
      // browse is where the two eligibility rules drifted apart (#9088), so the
      // rule it applies is stated here, where anyone changing this list reads
      // it.
      final plans = await QuestPlansRepo.getMany(
        courseIds,
        requireMissions: true,
      );
      return Result.value(plans);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'courseIds': courseIds});
      return Result.error(e);
    }
  }
}
