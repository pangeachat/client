import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_filter.dart';
import 'package:fluffychat/features/course_plans/courses/course_language_lock.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_client_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/repo/quest_plans_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/course_search_controller.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';

class NewCourseSearchController
    extends CourseSearchController<CoursePlanModel> {
  final Client client;
  final String? spaceId;

  /// One page of the plan search. Tests replace the CMS read.
  final Future<({List<CoursePlanModel> quests, bool hasNextPage})> Function({
    required CourseFilter filter,
    int page,
  })
  searchPlans;

  NewCourseSearchController({
    required this.client,
    this.spaceId,
    this.searchPlans = QuestPlansRepo.searchByFilter,
  }) : super(getCourseName: (c) => c.title);

  /// Whether the course being changed has been checked for the language it is
  /// held to. Kept only once the check succeeds, so Try again repeats one that
  /// failed.
  bool _languageLockChecked = false;

  /// Holds the search to the course's language when "Change course" may not
  /// leave it ([CourseLanguageLock.lockedCourseLanguage]). Creating a course
  /// has no space, and nothing to hold.
  Future<void> _applyCourseLanguageLock() async {
    final spaceId = this.spaceId;
    if (_languageLockChecked || spaceId == null) return;
    final locked = await client.getRoomById(spaceId)?.lockedCourseLanguage();
    _languageLockChecked = true;
    if (locked != null) lockTargetLanguage(locked);
  }

  int _currentPage = 1;
  List<CoursePlanModel> _accumulatedCourses = [];

  /// With no level picked the list runs lowest level first (#9409). The
  /// catalog orders levels by their code, which puts Pre-A1 after C2, so the
  /// Pre-A1 courses are read first and every other level after them.
  bool _preA1Loaded = false;

  bool get _readingPreA1 => levelFilter.value == null && !_preA1Loaded;

  CourseFilter get _filter {
    final level = levelFilter.value;
    return CourseFilter(
      targetLanguage: targetLanguageFilter.value,
      cefrLevel: level ?? (_readingPreA1 ? LanguageLevelTypeEnum.preA1 : null),
      exceptCefrLevel: level == null && !_readingPreA1
          ? LanguageLevelTypeEnum.preA1
          : null,
    );
  }

  @override
  AddCourseTileContent courseToTileContent(CoursePlanModel course) =>
      CoursePlanAddCourseTileContent(course);

  @override
  void reset() {
    _currentPage = 1;
    _accumulatedCourses = [];
    _preA1Loaded = false;
  }

  @override
  void onSelect(CoursePlanModel course, BuildContext context) async {
    final existingRoom = client.getRoomByCourseId(course.uuid);
    final spaceId = this.spaceId;
    if (spaceId != null) {
      context.go(
        WorkspaceNav.openCoursePage(
          GoRouterState.of(context).uri,
          RoomSubpageEnum.addcourse,
          courseId: course.uuid,
          initialLanguageFilter: targetLanguageFilter.value?.langCode,
          levelFilter: levelFilter.value,
        ),
      );
      return;
    }

    if (existingRoom == null) {
      _openCreateCourse(course.uuid, context);
      return;
    }

    final action = await showAdaptiveDialog<int>(
      barrierDismissible: true,
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 256),
          child: Center(child: Text(course.title, textAlign: TextAlign.center)),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 256, maxHeight: 256),
          child: Text(
            L10n.of(context).alreadyInCourseWithID,
            textAlign: TextAlign.center,
          ),
        ),
        actions: [
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(0),
            bigButtons: true,
            child: Text(L10n.of(context).createCourse),
          ),
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(1),
            bigButtons: true,
            child: Text(L10n.of(context).goToExistingCourse),
          ),
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(null),
            bigButtons: true,
            child: Text(L10n.of(context).cancel),
          ),
        ],
      ),
    );

    if (!context.mounted) return;

    if (action == 0) {
      _openCreateCourse(course.uuid, context);
    } else if (action == 1) {
      if (existingRoom.isSpace) {
        // world_v2: token nav to the existing course card (sets the map filter +
        // course panel), not the legacy /rooms/spaces path.
        context.go(
          WorkspaceNav.openCourse(
            GoRouterState.of(context).uri,
            existingRoom.id,
          ),
        );
      } else {
        ErrorHandler.logError(
          e: "Existing course room is not a space",
          data: {'roomId': existingRoom.id, 'courseId': course.uuid},
        );
        context.go(
          WorkspaceNav.openRoomById(
            GoRouterState.of(context).uri,
            existingRoom.id,
          ),
        );
      }
    }
  }

  void _openCreateCourse(String courseId, BuildContext context) {
    final lang = targetLanguageFilter.value?.langCode;
    context.go(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.own,
        createCourseId: courseId,
        levelFilter: levelFilter.value,
        allLevelsFilter: levelFilter.value == null,
        initialLanguageFilter: lang,
        allLanguagesFilter: lang == null,
      ),
    );
  }

  @override
  void onNotFound(BuildContext context) => context.go(PRoutes.chatsList);

  @override
  Future<void> fetchAndAppend(int generation) async {
    try {
      await _applyCourseLanguageLock();
      if (disposed || loadGeneration != generation) return;
      // world_v2: the picker lists v3 quest-plans only — the v1 course-plans
      // collection is retired. [QuestPlansRepo] adapts each quest into a
      // synthesized [CoursePlanModel] so the existing card / chip / detail UI
      // renders it; the quest's uuid is shared with the room's
      // `pangea.course_plan` state event, lighting up the Course Plan tab and
      // world map after creation.
      var questsResp = await searchPlans(filter: _filter, page: _currentPage);
      if (disposed || loadGeneration != generation) return;
      _accumulatedCourses = [..._accumulatedCourses, ...questsResp.quests];
      _currentPage++;

      // The last Pre-A1 page is followed at once by the first page of the
      // other levels: few languages have Pre-A1 courses, and an empty first
      // load would read as an empty catalog.
      if (_readingPreA1 && !questsResp.hasNextPage) {
        _preA1Loaded = true;
        _currentPage = 1;
        questsResp = await searchPlans(filter: _filter, page: _currentPage);
        if (disposed || loadGeneration != generation) return;
        _accumulatedCourses = [..._accumulatedCourses, ...questsResp.quests];
        _currentPage++;
      }

      setFullyLoaded(!questsResp.hasNextPage);
      setLoadedCourses(_accumulatedCourses);
      setFilteredCourses(AsyncLoaded(filteredCourses));
    } catch (e, s) {
      if (disposed || loadGeneration != generation) return;
      ErrorHandler.logError(e: e, s: s, data: {'filter': _filter.toJson()});
      setFilteredCourses(AsyncError(e));
    }
  }
}
