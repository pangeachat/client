import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' as sdk;

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/analytics_access/course_settings_model.dart';
import 'package:fluffychat/features/course_access/course_access.dart';
import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_builder.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/widgets/course_access_sheet.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/pangea/spaces/course_participants.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/own/course_creation_settings_widget.dart';
import 'package:fluffychat/routes/courses/own/selected_course_view.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

enum SelectedCourseMode { launch, addToSpace }

class SelectedCourse extends StatefulWidget {
  final String courseId;
  final SelectedCourseMode mode;

  /// In addToSpace mode, the ID of the space to add the course to.
  /// In join mode, the ID of the space to join that already has this course.
  final String? spaceId;

  final Widget? closeButton;

  const SelectedCourse(
    this.courseId,
    this.mode, {
    super.key,
    this.spaceId,
    this.closeButton,
  });

  @override
  SelectedCourseController createState() => SelectedCourseController();
}

class SelectedCourseController extends State<SelectedCourse>
    with CoursePlanProvider {
  /// The preview modules list's outline loader (#7826).
  QuestObjectivesLoader? _objectivesLoader;

  QuestObjectivesLoader get objectivesProvider => _objectivesLoader ??=
      QuestObjectivesLoader(client: Matrix.of(context).client);

  /// The access setting the course is created with.
  CourseAccess access = CourseAccess.initial;

  /// Whether joining the new course requires sharing learning analytics.
  bool requireAnalyticsAccess = true;

  @override
  initState() {
    super.initState();
    loadCourse(widget.courseId);
    objectivesProvider.loadOutline(widget.courseId);
  }

  @override
  void didUpdateWidget(covariant SelectedCourse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courseId != widget.courseId) {
      loadCourse(widget.courseId);
      objectivesProvider.loadOutline(widget.courseId);
    }
  }

  @override
  void dispose() {
    _objectivesLoader?.dispose();
    super.dispose();
  }

  /// Whether the course already has a plan, so this page changes it and does
  /// not add one.
  bool get _hasPlan {
    final spaceId = widget.spaceId;
    if (spaceId == null) return false;
    return Matrix.of(context).client.getRoomById(spaceId)?.coursePlan != null;
  }

  /// Asks before a plan change on a course students have joined, which
  /// stands in here for "the course has progress". True when the change may
  /// go ahead.
  Future<bool> _confirmPlanChange() async {
    final spaceId = widget.spaceId;
    final space = spaceId == null
        ? null
        : Matrix.of(context).client.getRoomById(spaceId);
    final current = space?.coursePlan;
    if (space == null || current == null || current.uuid == widget.courseId) {
      return true;
    }
    // Behind the loading dialog, which also shows a failure: the plan is not
    // changed without knowing whether students would lose their place.
    final lookup = await showFutureLoadingDialog(
      context: context,
      future: () =>
          space.requestParticipants([sdk.Membership.join], false, true),
    );
    final joined = lookup.result;
    if (!mounted || joined == null) return false;
    if (CourseParticipants.from(joined).members.isEmpty) return true;
    final l10n = L10n.of(context);
    final answer = await showOkCancelAlertDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.changeCoursePlanConfirmTitle,
      message: l10n.changeCoursePlanConfirmMessage(CanDoTerm.plural),
      okLabel: l10n.changeCoursePlan,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    return answer == OkCancelResult.ok;
  }

  String get title {
    switch (widget.mode) {
      case SelectedCourseMode.launch:
        final quest = course;
        return quest != null
            ? L10n.of(context).newCourseWithTitle(quest.title)
            : L10n.of(context).newCourseWithoutTitle;
      case SelectedCourseMode.addToSpace:
        return _hasPlan
            ? L10n.of(context).changeCoursePlan
            : L10n.of(context).addCoursePlan;
    }
  }

  String get buttonText {
    switch (widget.mode) {
      case SelectedCourseMode.launch:
        return L10n.of(context).createCourse;
      case SelectedCourseMode.addToSpace:
        return _hasPlan
            ? L10n.of(context).changeCoursePlan
            : L10n.of(context).addCoursePlan;
    }
  }

  AddCourseTileContent? get content {
    final course = this.course;
    if (course == null) return null;
    return CoursePlanAddCourseTileContent(course);
  }

  Future<void> submit() async {
    final course = this.course!;
    switch (widget.mode) {
      case SelectedCourseMode.launch:
        return launchCourse(widget.courseId, course);
      case SelectedCourseMode.addToSpace:
        return addCourseToSpace(course);
    }
  }

  Future<void> launchCourse(String courseId, CoursePlanModel course) async {
    final client = Matrix.of(context).client;
    final Completer<String> completer = Completer<String>();
    // Navigation does not wait: the new-course page shows its own progress
    // while the space is created, and its buttons wait for the course's own
    // Can-Do list, whose save starts as soon as the space exists.
    client
        .createPangeaSpace(
          name: course.title,
          topic: course.description,
          avatarUrl: course.imageUrl?.toString(),
          visibility: access.visibility,
          joinRules: access.joinRule,
          initialState: [
            sdk.StateEvent(
              type: PangeaEventTypes.coursePlan,
              content: CoursePlanEvent(
                uuid: courseId,
                l2: course.targetLanguage,
              ).toJson(),
            ),
            sdk.StateEvent(
              type: PangeaEventTypes.courseSettings,
              content: CourseSettingsModel(
                requireAnalyticsAccess: requireAnalyticsAccess,
              ).toJson(),
            ),
            sdk.StateEvent(
              type: PangeaEventTypes.teacherMode,
              content: const TeacherModeModel(
                enabled: false,
                xpToCompleteObjective: kNewCourseXpToCompleteObjective,
              ).toJson(),
            ),
          ],
          spaceChild: 0,
        )
        .then<void>((spaceId) {
          completer.complete(spaceId);
          _saveNewCanDoList(client, spaceId, courseId);
        })
        .catchError((error) => completer.completeError(error));

    context.go(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.own,
        createCourseId: widget.courseId,
        showNewCourseInvitePage: true,
      ),
      extra: completer,
    );
  }

  /// Starts saving the new course's own Can-Do list, so the course gets it
  /// even if the admin leaves the new-course page at once. That page's buttons
  /// wait on the same save and show its failure, and let the admin try again.
  /// This reports the failure (once, however many handlers it reaches), so the
  /// team can give the course its list if the admin never tries again.
  void _saveNewCanDoList(sdk.Client client, String spaceId, String questId) {
    final room = client.getRoomById(spaceId);
    if (room == null) {
      // createPangeaSpace gave up waiting for the room and reported that. The
      // new-course page's buttons save the list once the room arrives.
      ErrorHandler.logError(
        e: CanDoListNotSavedException(
          save: CanDoListSave.newCourse,
          reason: CanDoListNotSavedReason.courseNotSynced,
          roomId: spaceId,
          questId: questId,
        ),
        data: {},
      );
      return;
    }
    unawaited(
      room
          .writeNewCanDoList(questId)
          .catchError(
            (Object e, StackTrace s) =>
                ErrorHandler.logError(e: e, s: s, data: {}),
          ),
    );
  }

  Future<void> chooseAccess() async {
    final chosen = await CourseAccessSheet.show(context, access);
    if (chosen == null || !mounted) return;
    setState(() => access = chosen);
  }

  void setRequireAnalyticsAccess(bool value) =>
      setState(() => requireAnalyticsAccess = value);

  /// Gives the space this quest behind a loading dialog. The new quest's
  /// Can-Do list is read first, which can take a while on a slow connection,
  /// and a failure stays on this page, so the admin can tap again.
  Future<void> addCourseToSpace(CoursePlanModel course) async {
    if (!await _confirmPlanChange() || !mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => _attachCourse(course),
    );
    final spaceId = result.result;
    if (!mounted || spaceId == null) return;
    context.go(
      WorkspaceNav.openCourse(
        GoRouterState.of(context).uri,
        spaceId,
        tab: SpaceSettingsTabs.course,
      ),
    );
  }

  /// Returns the space's id once it has the quest.
  Future<String> _attachCourse(CoursePlanModel course) async {
    final spaceId = widget.spaceId;
    if (spaceId == null) {
      throw Exception("Space ID is null");
    }

    final space = Matrix.of(context).client.getRoomById(spaceId);

    if (space == null) {
      throw Exception("Space not found");
    }

    await space.addCourseToSpace(
      widget.courseId,
      targetLanguage: course.targetLanguage,
    );

    if (space.name.isEmpty) {
      await space.setName(course.title);
    }

    if (space.topic.isEmpty) {
      await space.setDescription(course.description);
    }
    return space.id;
  }

  @override
  Widget build(BuildContext context) => SelectedCourseView(
    closeButton: widget.closeButton,
    title: title,
    summary: null,
    course: course,
    content: content,
    loading: loadingCourse,
    hasError: courseError != null,
    onTapCta: submit,
    ctaButtonText: buttonText,
    objectivesProvider: _objectivesLoader,
    creationSettings: widget.mode == SelectedCourseMode.launch
        ? CourseCreationSettings(
            access: access,
            onTapAccess: chooseAccess,
            requireAnalyticsAccess: requireAnalyticsAccess,
            onChangedRequireAnalyticsAccess: setRequireAnalyticsAccess,
          )
        : null,
  );
}
