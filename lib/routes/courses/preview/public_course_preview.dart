import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_builder.dart';
import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/own/selected_course_view.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class PublicCoursePreview extends StatefulWidget {
  final String? roomID;
  final Widget? closeButton;

  const PublicCoursePreview({
    super.key,
    required this.roomID,
    this.closeButton,
  });

  @override
  PublicCoursePreviewController createState() =>
      PublicCoursePreviewController();
}

class PublicCoursePreviewController extends State<PublicCoursePreview>
    with CoursePlanProvider {
  RoomSummaryResponse? roomSummary;
  Object? roomSummaryError;
  bool loadingRoomSummary = false;

  /// The summary loaded but names no course — no room behind the link, or a
  /// room with no course plan. A known state ("Course not found"), unlike a
  /// summary request that failed outright (#380).
  bool courseNotFound = false;

  /// The preview modules list's outline loader (#7826). Created lazily — the
  /// quest id arrives with the room summary.
  QuestObjectivesLoader? _objectivesLoader;

  QuestObjectivesLoader get objectivesProvider => _objectivesLoader ??=
      QuestObjectivesLoader(client: Matrix.of(context).client);

  @override
  initState() {
    super.initState();
    _loadSummary();
  }

  @override
  void didUpdateWidget(covariant PublicCoursePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.roomID != oldWidget.roomID) {
      final oldRoomID = oldWidget.roomID;
      if (oldRoomID != null) CoursePreviewPlans.clear(shortRoomId(oldRoomID));
      _loadSummary();
    }
  }

  @override
  void dispose() {
    final roomID = widget.roomID;
    if (roomID != null) CoursePreviewPlans.clear(shortRoomId(roomID));
    _objectivesLoader?.dispose();
    super.dispose();
  }

  /// world_v2: the public course preview is route-driven
  /// (`/courses/preview/:courseroomid`) because its parent `/courses…` segments
  /// render a blank `EmptyPage`. A plain auto-pop back surfaces that blank page
  /// (#7400). The preview has a single entry mode — the browse-public list — so
  /// back returns to that list (`addcourse:browse`) over the world map, mirroring
  /// the route-driven course-detail fix (#7092).
  void back() {
    context.go(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.browse,
      ),
    );
  }

  bool get loading => loadingCourse || loadingRoomSummary;
  bool get hasError =>
      (courseError != null || (!loadingCourse && course == null)) ||
      (roomSummaryError != null ||
          (!loadingRoomSummary && roomSummary == null));

  String get title {
    final course = this.course;
    final summary = roomSummary;
    final summaryDisplayName = summary?.displayName;
    if (summaryDisplayName != null) {
      return L10n.of(context).joinCourseWithTitle(summaryDisplayName);
    }

    if (course != null) {
      return L10n.of(context).joinCourseWithTitle(course.title);
    }

    return L10n.of(context).joinWithClassCode;
  }

  AddCourseTileContent? get content {
    final summary = roomSummary;
    final course = this.course;
    if (summary == null || course == null) return null;

    final avatarUrl = summary.avatarUrl;
    return CombinedAddCourseTileContent(
      title: summary.displayName ?? course.title,
      imageUrl: avatarUrl != null ? Uri.tryParse(avatarUrl) : null,
      members: summary.joinedMemberCount,
      courseId: summary.coursePlan?.uuid,
      courseListRules: summary.courseListRules,
      isKnock: summary.joinRule == JoinRules.knock,
      expandedContent: course.description,
    );
  }

  Future<void> _loadSummary() async {
    try {
      final roomID = widget.roomID;
      if (roomID == null) {
        throw Exception("roomID is required");
      }

      setState(() {
        loadingRoomSummary = true;
        roomSummaryError = null;
        courseNotFound = false;
      });

      final roomIds = [fullRoomId(roomID)];
      final roomSummariesResponse = await Matrix.of(context).client
          .loadRoomSummaries(
            roomIds,
            l1Code: MatrixState.pangeaController.userController.userL1Code,
          );

      final roomSummary = roomSummariesResponse[fullRoomId(roomID)];
      if (roomSummary == null) {
        courseNotFound = true;
        throw Exception("Room summary not found");
      }

      this.roomSummary = roomSummary;
    } catch (e, s) {
      roomSummaryError = e;
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomID': widget.roomID, 'roomSummary': roomSummary?.toJson()},
        // A link to no course is a known state; a failed request is breakage.
        level: courseNotFound ? SentryLevel.warning : null,
      );
    } finally {
      if (mounted) {
        setState(() {
          loadingRoomSummary = false;
        });
      }
    }

    final planUuid = roomSummary?.coursePlan?.uuid;
    if (planUuid != null) {
      if (mounted) {
        // The course's own list, as a member sees it (#9848).
        final listRules = roomSummary?.courseListRules ?? CourseListRules.none;
        // Scope the map to this course the moment the plan id is known — the
        // URL only carries the room id, so the page publishes the resolution
        // (#7826).
        CoursePreviewPlans.publish(
          shortRoomId(widget.roomID!),
          planUuid,
          rules: listRules,
        );
        objectivesProvider.loadOutline(
          planUuid,
          previewRules: listRules,
          previewRoomId: fullRoomId(widget.roomID!),
        );
      }
      await loadCourse(planUuid);
    } else {
      // A failed or empty summary was already reported in the catch above;
      // a second report of the same state split it across two Sentry issues
      // (CLIENT-EQP, CLIENT-EQQ). Only a summary that loaded without a plan
      // is new here.
      if (roomSummaryError == null) {
        ErrorHandler.logError(
          e: Exception("No course plan found in room summary"),
          data: {'roomID': widget.roomID, 'roomSummary': roomSummary?.toJson()},
          level: SentryLevel.warning,
        );
      }
      if (mounted) {
        setState(() {
          // A summary that loaded but carries no plan is a link to no course;
          // a failed summary request stays the generic error.
          if (roomSummaryError == null) courseNotFound = true;
          // loadCourse never runs on this path, so its loading flag would
          // otherwise hold the page on an endless spinner (#380).
          loadingCourse = false;
          roomSummaryError = Exception("No course plan found in room summary");
        });
      }
    }
  }

  Future<void> joinWithCode(String code) async {
    if (code.isEmpty) {
      return;
    }

    final client = Matrix.of(context).client;
    final result = await SpaceCodeController.joinSpaceWithCode(
      code,
      context: context,
      client: client,
    );
    final joinResp = result.result;
    if (joinResp == null) return;

    await SpaceCodeController.navigateAfterJoin(context, client, joinResp);
  }

  Future<void> joinCourse() async {
    if (widget.roomID == null) {
      throw Exception("roomID is required");
    }

    final roomID = widget.roomID;

    final client = Matrix.of(context).client;
    var joined = client.hasJoinedRoomWithState(roomID!);
    if (!joined && client.getRoomById(roomID)?.membership == Membership.join) {
      // An empty joined room in the local copy (#10078): the course page
      // would open with no course in it, so take the room from the server.
      // False means the server no longer has the account in it: ask to join.
      final loaded = await showFutureLoadingDialog<bool>(
        context: context,
        future: () => client.ensureJoinedRoomWithState(roomID),
      );
      if (loaded.isError || !mounted) return;
      joined = loaded.result == true;
    }
    if (joined) {
      if (mounted) {
        context.go(
          WorkspaceNav.openCourse(GoRouterState.of(context).uri, roomID),
        );
      }
      return;
    }

    final knock = roomSummary?.joinRule == JoinRules.knock;
    if (knock) {
      final knockResult = await showFutureLoadingDialog<KnockOutcome>(
        context: context,
        future: () async {
          try {
            return await client.knockUnlessJoined(roomID);
          } catch (e, s) {
            ErrorHandler.logError(e: e, s: s, data: {'roomID': roomID});
            rethrow;
          }
        },
      );
      // Only confirm the knock when it actually reached the server. On failure
      // the loading dialog has already surfaced the error; show "You have
      // knocked" only on success so it can't report a knock that never landed.
      final outcome = knockResult.result;
      if (outcome == null || !mounted) return;
      if (outcome == KnockOutcome.alreadyJoined) {
        context.go(
          WorkspaceNav.openCourse(GoRouterState.of(context).uri, roomID),
        );
        return;
      }
      await showOkAlertDialog(
        context: context,
        title: L10n.of(context).youHaveKnocked,
        message: L10n.of(context).knockDesc,
      );
      return;
    }

    final accessCheckResp = await showFutureLoadingDialog<JoinResponse>(
      context: context,
      future: () => client.joinRoomWithAccessCheck(widget.roomID!),
    );
    final joinResp = accessCheckResp.result;
    if (joinResp == null) return;

    final room = client.getRoomById(joinResp.roomId);
    if (room == null) return;

    final handler = JoinRoomAnalyticsAccessHandler(joinResp, room);
    final joinedRoomId = await handler.handle(context);
    if (!mounted) return;

    context.go(
      WorkspaceNav.openCourse(GoRouterState.of(context).uri, joinedRoomId),
    );
  }

  @override
  Widget build(BuildContext context) => SelectedCourseView(
    closeButton: widget.closeButton,
    title: title,
    summary: roomSummary,
    course: course,
    content: content,
    loading: loading,
    hasError: hasError,
    unavailableMessage: courseNotFound
        ? L10n.of(context).courseNotFound
        : courseError is MissingQuestException
        ? L10n.of(context).missingCourseOutline
        : null,
    onTapCta: joinCourse,
    ctaButtonText: roomSummary?.joinRule == JoinRules.knock
        ? L10n.of(context).knock
        : L10n.of(context).join,
    objectivesProvider: _objectivesLoader,
  );
}
