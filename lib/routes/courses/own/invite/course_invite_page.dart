import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart' hide Visibility;

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_builder.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_client_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_cta_row.dart';
import 'package:fluffychat/routes/courses/course_info_chip_widget.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class CourseInvitePage extends StatefulWidget {
  final String courseId;
  final Completer<String>? courseCreationCompleter;

  const CourseInvitePage(
    this.courseId, {
    super.key,
    this.courseCreationCompleter,
  });

  @override
  CourseInvitePageController createState() => CourseInvitePageController();
}

class CourseInvitePageController extends State<CourseInvitePage>
    with CoursePlanProvider {
  @override
  void initState() {
    super.initState();
    loadCourse(widget.courseId);
  }

  @override
  void didUpdateWidget(CourseInvitePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courseId != widget.courseId) {
      loadCourse(widget.courseId);
    }
  }

  Future<String> getSpaceId() async {
    // Resolve the client before any await. The page is routed away from while
    // the creation completer or the state sync is still pending, and reading
    // `context` on a disposed State throws a null check (CLIENT-EYE / EYF).
    final client = Matrix.of(context).client;
    final completer = widget.courseCreationCompleter;
    if (completer == null) {
      // No live creation completer (reload / back). The route param is the
      // course PLAN uuid; the created space carries it in its coursePlan state
      // event, so resolve the already-created space rather than throwing. A
      // room matched this way already has that state, so no sync wait is needed.
      // (initState redirects away when no such room exists; this throw is a
      // belt-and-suspenders for that race.)
      final room = client.getRoomByCourseId(widget.courseId);
      if (room == null) {
        throw Exception("No course room for plan ${widget.courseId}");
      }
      return room.id;
    }
    final spaceId = await completer.future;
    final room = client.getRoomById(spaceId);

    final roomStateStream = client.onRoomState.stream;
    final futures = [
      if (room == null) roomStateStream.firstWhere((e) => e.roomId == spaceId),
      if (room?.coursePlan == null)
        roomStateStream.firstWhere(
          (e) =>
              e.roomId == spaceId &&
              e.state.type == PangeaEventTypes.coursePlan,
        ),
      // Wait for the courseSettings state event to be PRESENT, not for its
      // value to be true. Keying on requireAnalyticsAccess conflates "state
      // synced" with "analytics enabled": once the user toggles analytics off,
      // every getSpaceId() call would otherwise hang 10s waiting for a
      // courseSettings event that never comes, then throw (#7799).
      if (room?.getState(PangeaEventTypes.courseSettings) == null)
        roomStateStream.firstWhere(
          (e) =>
              e.roomId == spaceId &&
              e.state.type == PangeaEventTypes.courseSettings,
        ),
    ];

    if (futures.isNotEmpty) {
      await Future.wait(futures).timeoutNamed(
        const Duration(seconds: 10),
        'course settings sync: course invite',
      );
    }

    return spaceId;
  }

  /// The new course's id, once the course has its own Can-Do list: what each
  /// button opens. It joins the save that started when the course was made,
  /// or tries again after one failed. A failure is the loading dialog's to
  /// show, and the admin can tap again.
  Future<String> _courseWithCanDoList() async {
    final client = Matrix.of(context).client;
    final spaceId = await getSpaceId();
    final course = client.getRoomById(spaceId);
    if (course == null) {
      throw CanDoListNotSavedException(
        save: CanDoListSave.newCourse,
        reason: CanDoListNotSavedReason.courseNotSynced,
        roomId: spaceId,
        questId: widget.courseId,
      );
    }
    // After a reload this page finds the course by its quest, and that can be
    // a course someone else runs. Only a course's admin saves its list.
    if (course.isRoomAdmin) {
      await course.writeNewCanDoList(widget.courseId);
    }
    return spaceId;
  }

  Future<bool> get _isPublic async {
    final client = Matrix.of(context).client;
    String spaceId;
    try {
      spaceId = await getSpaceId();
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"created_course_id": widget.courseId},
      );
      return true;
    }
    // The page can be gone by the time the creation resolves; its switch will
    // never render, so don't spend a directory read on it.
    if (!mounted) return true;

    try {
      final visibility = await client.getRoomVisibilityOnDirectory(spaceId);
      return visibility == Visibility.public;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {"space_id": spaceId});
      return true;
    }
  }

  /// The course's require-analytics setting, or null for a Protected course,
  /// which always shares analytics with its admins (the server forces it on
  /// and refuses turning it off), so the page offers no switch.
  Future<bool?> get _requireAnalyticsAccess async {
    final client = Matrix.of(context).client;
    String spaceId;
    try {
      spaceId = await getSpaceId();
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"created_course_id": widget.courseId},
      );
      return true;
    }

    final room = client.getRoomById(spaceId);
    if (room == null) return true;
    if (room.isProtectedCourse) return null;
    return room.requireAnalyticsAccess;
  }

  Future<void> _setVisibility(bool value) async {
    final client = Matrix.of(context).client;
    try {
      final spaceId = await getSpaceId();
      await client.setRoomVisibilityOnDirectory(
        spaceId,
        visibility: value ? Visibility.public : Visibility.private,
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"created_course_id": widget.courseId, "visibility": value},
      );
      rethrow;
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> _setRequireAnalyticsAccess(bool value) async {
    final client = Matrix.of(context).client;
    try {
      final spaceId = await getSpaceId();
      final room = client.getRoomById(spaceId);
      if (room == null) {
        throw Exception('Room not found');
      }

      await room.setRequireAnalyticsAccess(value);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"created_course_id": widget.courseId, "visibility": value},
      );
      rethrow;
    } finally {
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    const avatarSize = 44.0;

    final theme = Theme.of(context);
    final client = Matrix.of(context).client;

    final header = course != null
        ? Container(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).pangea.goldGraphic),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              spacing: 16.0,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  spacing: 10.0,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.map_outlined, size: 40.0),
                    Flexible(
                      child: Text(
                        course!.title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                CourseInfoChips(
                  widget.courseId,
                  courseRoomId: Matrix.of(
                    context,
                  ).client.getRoomByCourseId(widget.courseId)?.id,
                  fontSize: 12.0,
                  iconSize: 12.0,
                ),
              ],
            ),
          )
        : loadingCourse
        ? const CircularProgressIndicator.adaptive()
        : const SizedBox();

    final buttons = CourseCtaColumn(
      actions: [
        CourseCtaAction(
          label: L10n.of(context).inviteYourFriends,
          icon: Icons.upload_file,
          onPressed: () async {
            final resp = await showFutureLoadingDialog(
              context: context,
              future: _courseWithCanDoList,
            );
            if (mounted && !resp.isError) {
              // world_v2: token nav, not the legacy /rooms/spaces
              // path. go_router runs the legacy redirect once, but
              // that path needs two passes to reach its token form,
              // so it stranded on a blank /courses/:id page (#7082).
              context.go(
                WorkspaceNav.openCoursePageFor(
                  GoRouterState.of(context).uri,
                  resp.result!,
                  RoomSubpageEnum.invite,
                ),
              );
            }
          },
        ),
        CourseCtaAction(
          label: L10n.of(context).playWithAI,
          onPressed: () async {
            final resp = await showFutureLoadingDialog(
              context: context,
              future: _courseWithCanDoList,
            );
            if (mounted && !resp.isError) {
              // world_v2: token nav to the course card (see #7082).
              context.go(
                WorkspaceNav.openCourse(
                  GoRouterState.of(context).uri,
                  resp.result!,
                  tab: SpaceSettingsTabs.course,
                ),
              );
            }
          },
        ),
      ],
    );

    return Scaffold(
      body: Padding(
        padding: EdgeInsets.all(16.0),
        child: Column(
          spacing: 32.0,
          children: [
            header,
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  spacing: 32.0,
                  children: [
                    Column(
                      spacing: 16.0,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const avatarSpace = avatarSize + 8.0;
                            final availableSpace = constraints.maxWidth - 24.0;

                            final visibleAvatars = min(
                              3,
                              (availableSpace / avatarSpace).floor() - 2,
                            );

                            return Row(
                              spacing: 8.0,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FutureBuilder(
                                  future: client.getProfileFromUserId(
                                    client.userID!,
                                  ),
                                  builder: (context, snapshot) {
                                    return Avatar(
                                      size: avatarSize,
                                      mxContent: snapshot.data?.avatarUrl,
                                      name:
                                          snapshot.data?.displayName ??
                                          client.userID!.localpart,
                                      userId: client.userID!,
                                    );
                                  },
                                ),
                                Avatar(
                                  userId: BotName.byEnvironment,
                                  size: avatarSize,
                                ),
                                ...List.generate(visibleAvatars, (index) {
                                  final pangea = Theme.of(context).pangea;
                                  return CircleAvatar(
                                    radius: avatarSize / 2,
                                    backgroundColor: pangea.goldContainer,
                                    child: Icon(
                                      Icons.person,
                                      size: 20.0,
                                      color: pangea.onGoldContainer,
                                    ),
                                  );
                                }),
                                const Icon(Icons.more_horiz, size: 24.0),
                              ],
                            );
                          },
                        ),
                        Text(
                          L10n.of(context).courseStartDesc,
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 16.0),
                      constraints: BoxConstraints(maxWidth: 400.0),
                      child: Column(
                        spacing: 8.0,
                        children: [
                          Row(
                            spacing: 8.0,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  L10n.of(context).visibilityToggleTitle,
                                  style: theme.textTheme.bodyMedium,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              FutureBuilder(
                                future: _isPublic,
                                builder: (context, snapshot) {
                                  final value = snapshot.data ?? true;
                                  return Switch(
                                    value: value,
                                    onChanged: (v) => showFutureLoadingDialog(
                                      context: context,
                                      future: () => _setVisibility(v),
                                    ),
                                    activeThumbColor: Theme.of(
                                      context,
                                    ).pangea.successFixedDim,
                                  );
                                },
                              ),
                            ],
                          ),
                          FutureBuilder(
                            future: _requireAnalyticsAccess,
                            builder: (context, snapshot) {
                              // Shown only once the setting is known: a
                              // Protected course (null) never flashes it.
                              final value = snapshot.data;
                              if (value == null) {
                                return const SizedBox.shrink();
                              }
                              return Row(
                                spacing: 8.0,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      L10n.of(
                                        context,
                                      ).requireAnalyticsAccessTitle,
                                      style: theme.textTheme.bodyMedium,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  Switch(
                                    value: value,
                                    onChanged: (v) => showFutureLoadingDialog(
                                      context: context,
                                      future: () =>
                                          _setRequireAnalyticsAccess(v),
                                    ),
                                    activeThumbColor: Theme.of(
                                      context,
                                    ).pangea.successFixedDim,
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            buttons,
          ],
        ),
      ),
    );
  }
}
