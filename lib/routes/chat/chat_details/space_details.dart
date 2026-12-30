import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/course_access/course_access.dart';
import 'package:fluffychat/features/course_access/course_access_room_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/token_params/course_details_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/common/widgets/course_access_sheet.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/routes/chat/chat_details/invite/pangea_invitation_selection.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/local_notifications_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The course (space) details page: owns the course-scoped state — the quest
/// outline, the space children's summaries, and the course-ping / space-gone
/// subscriptions — and renders [SpaceDetailsContent] under the card's header
/// ([SpaceDetailsHeader], the shared panel chrome seating the panel's close
/// control). Non-space rooms render through [ChatDetailsContent] instead —
/// see the shared `ChatDetails` entry.
class SpaceDetails extends StatefulWidget {
  final Room room;
  final Widget? embeddedCloseButton;

  /// The course-page section from the course token to scroll to.
  final SpaceSettingsTabs? activeTab;

  /// Whether [activeTab]'s full subpage ("See all") is pushed over the
  /// course card, from the course token's `<section>/all` param.
  final bool expandedSection;

  const SpaceDetails({
    super.key,
    required this.room,
    this.embeddedCloseButton,
    this.activeTab,
    this.expandedSection = false,
  });

  @override
  SpaceDetailsController createState() => SpaceDetailsController();
}

class SpaceDetailsController extends State<SpaceDetails> {
  late final QuestObjectivesLoader _objectivesProvider;

  /// A ping can land WHILE the course page is open — nothing remounts then,
  /// so re-run the ping capture when this course's timeline gains one.
  StreamSubscription? _coursePingSub;

  StreamSubscription? _spaceGoneSubscription;

  /// The course's access setting, for the More section's "Who can join?" row.
  /// Null until fetched, or when it matches none of the three settings.
  CourseAccess? courseAccess;

  Room get room => widget.room;

  QuestObjectivesLoader get objectivesProvider => _objectivesProvider;

  /// The pushed subpage from the course token, sharing the token's own
  /// expandable-section rule so the panel's back arrow and this page can't
  /// disagree about what is pushed.
  SpaceSettingsTabs? get expandedSection => CourseDetailsTokenParam(
    activeTab: widget.activeTab,
    expanded: widget.expandedSection,
  ).expandedSection;

  String? get _questId => room.coursePlan?.uuid;

  /// The notifications dialog gives way to a tutorial on this visit and stays
  /// unseen, so a later visit offers it again (get-the-app.instructions.md).
  bool get _tutorialRunningOrAboutToStart {
    final tutorials = MatrixState.tutorialOverlayController;
    return tutorials.hasActiveSequence ||
        TutorialSequences.courseOrientationSequence.any(tutorials.isPending);
  }

  @override
  void initState() {
    super.initState();

    _objectivesProvider = QuestObjectivesLoader(
      client: Matrix.of(context).client,
    );

    _objectivesProvider.loadOutline(_questId, courseRoomId: room.id);
    _loadCourseAccess();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _handleCoursePing();

      if (!mounted) return;
      await SpaceGoneGate.maybeShowDialog(context, room.id);

      // What the course tutorial's own trigger waits for: until then every
      // tutorial reads as already seen.
      await TutorialSeenBackfill.instance.ensureResolved();
      if (!mounted || _tutorialRunningOrAboutToStart) return;
      Matrix.of(context).showEnableNotificationsDialog(context);
    });

    _coursePingSub = room.client.onSync.stream
        .where((sync) {
          final events = sync.rooms?.join?[room.id]?.timeline?.events;
          return events?.any(
                (e) =>
                    e.content[CoursePingConstants.coursePingActivityId]
                        is String &&
                    e.content[CoursePingConstants.coursePingRoomId] is String,
              ) ??
              false;
        })
        .listen((_) => _handleCoursePing());

    // A deletion or kick while this space is open arrives as a leave sync
    _spaceGoneSubscription = room.client.onSync.stream
        .where((s) => s.rooms?.leave?.containsKey(room.id) ?? false)
        .listen((_) {
          if (mounted) SpaceGoneGate.maybeShowDialog(context, room.id);
        });
  }

  @override
  void didUpdateWidget(covariant SpaceDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SpaceGoneGate.maybeShowDialog(context, room.id);
      });
      _handleCoursePing();
      _objectivesProvider.loadOutline(_questId, courseRoomId: room.id);
      courseAccess = null;
      _loadCourseAccess();
    }
  }

  @override
  void dispose() {
    _coursePingSub?.cancel();
    _spaceGoneSubscription?.cancel();
    _objectivesProvider.dispose();
    super.dispose();
  }

  Future<void> _handleCoursePing() async {
    final event = await room.unreadCoursePingEvent;
    if (event == null) {
      // Back on the course with no unread ping left: this course's badge
      // pass (course plan card, session tile) is over. See #8319.
      CoursePingBadgeCache.clearForCourse(room.id);
      return;
    }

    // Stash the pinged activity/session BEFORE setting the read marker — the
    // badges render from this cache for the rest of the visit, while the
    // marker makes the next visit start clean.
    final activityId = event.content[CoursePingConstants.coursePingActivityId];
    final sessionRoomId = event.content[CoursePingConstants.coursePingRoomId];
    if (activityId is String && sessionRoomId is String) {
      CoursePingBadgeCache.set((
        courseId: room.id,
        activityId: activityId,
        sessionRoomId: sessionRoomId,
        senderId: event.senderId,
      ));
    }

    try {
      await room.setReadMarker(event.eventId);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          'where': 'setReadMarker',
          'eventId': event.eventId,
          'roomId': room.id,
        },
      );
    }
  }

  /// Open the invite flow beside the card, seated on the most relevant contact
  /// filter (knocking users first). Members are requested first so the knock
  /// check can't run against a not-yet-loaded list (the SDK short-circuits
  /// once the list is complete). See `routing.instructions.md`.
  Future<void> openInvite() async {
    try {
      await room.requestParticipants(
        [Membership.join, Membership.invite, Membership.knock],
        false,
        true,
      );
    } catch (_) {
      // Fall through: the filter degrades to the non-knock default.
    }
    if (!mounted) return;
    _goToCoursePage(
      WorkspaceNav.openCoursePage(
        GoRouterState.of(context).uri,
        RoomSubpageEnum.invite,
        filter: InvitationFilter.defaultForRoom(room),
      ),
    );
  }

  /// Go to a management page, which claims focus as it mounts
  /// (routing.instructions.md, "Every panel is a named group to assistive
  /// tech"). Under width pressure the card folds beneath the page and takes
  /// the pressed control with it, so the focus history is dropped first. A
  /// page that is already open mounts nothing, so focus is left where it is.
  void _goToCoursePage(String location) {
    if (location != GoRouterState.of(context).uri.toString()) {
      PanelEntryIntent.instance.armForSwap();
    }
    context.go(location);
  }

  Future<void> _loadCourseAccess() async {
    if (!room.isRoomAdmin) return;
    final roomId = room.id;
    try {
      final access = await room.fetchCourseAccess();
      if (mounted && room.id == roomId) setState(() => courseAccess = access);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'room_id': roomId});
    }
  }

  Future<void> chooseCourseAccess() async {
    // A Protected course's kind is changed only on the educator dashboard:
    // the sheet shows it and offers nothing to apply.
    if (room.isProtectedCourse) {
      await CourseAccessSheet.show(context, courseAccess, isProtected: true);
      return;
    }
    // The row was read when the page opened, and another admin or device may
    // have changed the course since, so the sheet opens on the course's
    // setting now and Done is compared with that, not with the row.
    final read = await showFutureLoadingDialog(
      context: context,
      future: room.fetchCourseAccess,
    );
    if (!mounted || read.isError) return;
    final current = read.result;
    setState(() => courseAccess = current);
    final chosen = await CourseAccessSheet.show(context, current);
    if (chosen == null || chosen == current || !mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => room.setCourseAccess(chosen),
    );
    if (!mounted) return;
    // A failed apply may have written the join rule and not the listing, so
    // the row shows what the server now holds rather than the old setting.
    if (result.isError) return _loadCourseAccess();
    setState(() => courseAccess = chosen);
  }

  /// Open a course-management page (edit / permissions / change-course)
  /// as the card's DETAIL — a `coursepage` panel beside the card that coexists
  /// when width allows and folds to a push when not, keeping the `?m=` filter
  /// and the rest of the workspace. See `routing.instructions.md`.
  void openCoursePage(RoomSubpageEnum page) => _goToCoursePage(
    WorkspaceNav.openCoursePage(GoRouterState.of(context).uri, page),
  );

  Future<void> leaveCourse() async {
    // Read before the leave. The leave lands in sync while the course's chats
    // are still being left, and the course's own panel then swaps this page
    // for RoomUnavailablePanel: with an activity session to leave, this page
    // is gone before the leave returns, and the learner was left on that
    // error panel (#10154). Same as DeleteSpaceDialog.show.
    final router = GoRouter.of(context);
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    final l10n = L10n.of(context);
    final course = room;
    final confirmed = await showOkCancelAlertDialog(
      context: rootContext,
      title: l10n.areYouSure,
      okLabel: l10n.leave,
      cancelLabel: l10n.no,
      message: l10n.leaveSpaceDescription,
      isDestructive: true,
    );
    if (confirmed != OkCancelResult.ok) return;
    final resp = await showFutureLoadingDialog(
      context: rootContext,
      future: course.leaveSpace,
    );
    if (resp.isError) return;
    // Leaving a course is the World/home reset: drop every panel and the
    // `?c=` scope, back to the world map at its personal default.
    router.go(WorkspaceNav.clearAll());
  }

  Future<void> addGroupChat() async {
    final groupName = await showTextInputDialog(
      context: context,
      title: L10n.of(context).createGroup,
      hintText: L10n.of(context).groupName,
      minLines: 1,
      maxLines: 1,
      maxLength: 64,
      validator: (text) {
        if (text.isEmpty) {
          return L10n.of(context).pleaseChoose;
        }
        return null;
      },
      okLabel: L10n.of(context).create,
      cancelLabel: L10n.of(context).cancel,
    );
    if (groupName == null) return;

    final resp = await showFutureLoadingDialog<String>(
      context: context,
      future: () async {
        final newRoomId = await Matrix.of(context).client.createPangeaGroupChat(
          groupName,
          initialState: [
            await Matrix.of(context).client.generateCustomJoinRules(
              JoinRules.knockRestricted,
              allowRoomId: room.id,
            ),
          ],
          powerLevelContentOverride: RoomDefaults.defaultPowerLevelsContent(),
        );

        try {
          await room.addToSpace(newRoomId);
          final newRoom = Matrix.of(context).client.getRoomById(newRoomId);
          if (newRoom != null && newRoom.spaceParents.isEmpty) {
            await Matrix.of(context).client
                .waitForRoomInSync(newRoomId)
                .timeoutNamed(
                  const Duration(seconds: 10),
                  'waitForRoomInSync: add chat to space',
                );
          }
          return newRoomId;
        } catch (e, s) {
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {'newRoomId': newRoomId, 'spaceId': room.id},
            level: e is TimeoutException
                ? SentryLevel.warning
                : SentryLevel.error,
          );

          if (e is TimeoutException) {
            return newRoomId;
          } else {
            rethrow;
          }
        }
      },
    );

    if (resp.isError || resp.result == null || !mounted) return;
    NavigationUtil.goToSpaceRoute(resp.result, ['invite'], context);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).courseDetails),
      container: true,
      child: Scaffold(
        body: Column(
          children: [
            SpaceDetailsHeader(this, room),
            Expanded(
              // Top inset only: sections pad themselves horizontally
              // ([SpaceDetailsContent.sectionPadding]) so the dividers
              // between them run edge-to-edge (#8357 design).
              child: Padding(
                padding: const EdgeInsets.only(
                  top: SpaceDetailsContent.bodyTopInset,
                ),
                child: MaxWidthBody(
                  maxWidth: 900,
                  showBorder: false,
                  withScrolling: false,
                  // Its own traversal group: Tab order follows on-screen
                  // position, and a scrolled page slides its first rows up
                  // under the header, where they would sort ahead of the
                  // header's controls (#9154).
                  child: FocusTraversalGroup(
                    child: SpaceDetailsContent(this, room),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
