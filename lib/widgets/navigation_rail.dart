import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/course_plans/map_border.dart';
import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/courses_list_client_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/course_avatar.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/extensions/unread_rooms_client_extension.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/pangea/spaces/knocking_users_builder.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/routes/home/pangea_logo_svg.dart';
import 'package:fluffychat/routes/world/workspace_dock.dart';
import 'package:fluffychat/utils/chat_list_handle_space_tap.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/navi_rail_item.dart';

class SpacesNavigationRail extends StatelessWidget {
  final GoRouterState state;
  final String? activeSpaceId;
  final double naviRailWidth;
  final bool showNavRail;

  const SpacesNavigationRail({
    required this.state,
    required this.activeSpaceId,
    required this.naviRailWidth,
    required this.showNavRail,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isColumnMode = FluffyThemes.isColumnMode(context);

    // The vertical rail is column-mode only; narrow screens use the bottom nav.
    if (!isColumnMode || !showNavRail) return const SizedBox.shrink();

    final client = Matrix.of(context).client;

    // world_v2: section + active space from route_facts (the single resolver),
    // using the shell's state so the rail can't disagree with the shell.
    final section = sectionFor(state.uri);
    final isChats = section == AppSection.chats;
    final isWorld = section == AppSection.world;

    // The Courses hub: lit while its panel is open — even under a persisting
    // `?c=` context (#8605) — or on the courses section with no active space
    // (the legacy /courses flow pages).
    final hubOpen = coursesHubIsOpen(state.uri);
    final isCourseFind =
        section == AppSection.courses && (hubOpen || activeSpaceId == null);

    final largeIconWidth = naviRailWidth - (isColumnMode ? 32.0 : 24.0);
    final smallIconWidth = naviRailWidth - (isColumnMode ? 40.0 : 32.0);

    // world_v2: the rail floats over the persistent map in the shared dock pill
    // (rounded, surface, elevated, outline-bordered) — the same chrome as the
    // top-right cluster, one source of truth. See workspace_dock.dart.
    return Padding(
      // Leave space for attributions widget to be visible
      padding: .only(bottom: 100),
      child: WorkspaceDock(
        child: Semantics(
          label: L10n.of(context).navOptionsLabel,
          container: true,
          // Browse-order key on the labeled container itself (#8755) — a
          // shell-level wrapper annotation formed an extra unlabeled node
          // that VoiceOver reordered by its own heuristics.
          sortKey: WorkspaceOrder.rail.sortKey,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: StreamBuilder(
              key: ValueKey(client.userID.toString()),
              stream: client.onSync.stream
                  .where((s) => s.hasRoomUpdate)
                  .rateLimit(const Duration(seconds: 1)),
              // Also rebuilt when the managed status changes, which decides
              // whether the Courses item is drawn and so where the tour's
              // Courses step points.
              builder: (context, _) => ListenableBuilder(
                listenable: ProtectedCourseStatusStore.instance,
                builder: (context, _) {
                  // The Courses hub's order, so the rail mirrors the list. The
                  // hub's filter pills and search narrow only the hub; the rail
                  // always shows every course.
                  final courses = client.sortedCourses(L10n.of(context));
                  final unreadRooms = client.unreadRooms;
                  final hideCoursesList = client.hidesCoursesList;
                  return AnimatedContainer(
                    width: naviRailWidth,
                    duration: FluffyThemes.animationDuration,
                    // world_v2 rail order (top→bottom): World · Chats · Courses ·
                    // joined spaces. (Profile/settings is no longer a rail slot;
                    // analytics opens from the top-right cluster.)
                    child: Column(
                      // Size the rail to its items — a floating bar over the map, not
                      // the full screen height; it still scrolls if the joined-spaces
                      // list overflows the viewport.
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: ListView(
                            shrinkWrap: true,
                            scrollDirection: Axis.vertical,
                            children: [
                              // 1. World map home — the Pangea brand mark, at the top
                              // of the rail. Chromeless and avatar-sized; the left
                              // indicator bar conveys selection. Coloured like the
                              // Chats and Courses icons: the theme icon colour,
                              // primary when selected (matching the mobile bar).
                              NaviRailItem(
                                isSelected: isWorld,
                                // Exclude the logo's semanticsLabel so VoiceOver reads
                                // only the button tooltip ("world"), not the logo name.
                                icon: ExcludeSemantics(
                                  child: PangeaLogoSvg(
                                    width: largeIconWidth,
                                    forceColor: Theme.of(
                                      context,
                                    ).iconTheme.color,
                                  ),
                                ),
                                selectedIcon: ExcludeSemantics(
                                  child: PangeaLogoSvg(
                                    width: largeIconWidth,
                                    forceColor: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                                onTap: () {
                                  // World is home: clear every panel (both columns)
                                  // and reveal the full map. See routing.instructions.md.
                                  context.go(WorkspaceNav.clearAll());
                                },
                                toolTip: L10n.of(context).world,
                                tutorialTargetId: TutorialTargetIds.navWorld,
                                naviRailWidth: naviRailWidth,
                              ),
                              // 2. Chats — the chat list. Chromeless (no box fill) and
                              // icon-sized to match the brand mark / course avatars
                              // (it used to render tiny on the default surface fill);
                              // the left indicator bar and a primary tint convey
                              // selection.
                              NaviRailItem(
                                isSelected: isChats,
                                icon: Icon(
                                  Icons.forum_outlined,
                                  size: smallIconWidth,
                                ),
                                selectedIcon: Icon(
                                  Icons.forum,
                                  size: smallIconWidth,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                onTap: () {
                                  // Token-only: the chats list is a left `chats` token
                                  // over the world path `/` (no legacy `/chats` path).
                                  context.go(
                                    WorkspaceNav.setSection(
                                      state.uri,
                                      const ChatsPanelToken(),
                                      // Replace open left panels rather than stack.
                                      keepRoom: false,
                                    ),
                                  );
                                },
                                toolTip: L10n.of(context).allChats,
                                tutorialTargetId: TutorialTargetIds.navChats,
                                unreadRooms: unreadRooms
                                    .where(
                                      (room) => room.firstSpaceParent == null,
                                    )
                                    .toList(),
                                naviRailWidth: naviRailWidth,
                              ),
                              // 3. Courses — opens the Courses panel (the courses
                              // you're in + add-course options) as a bare `addcourse`
                              // left token. The Material map icon; chromeless, the bar
                              // and a primary tint convey selection. keepRoom:false
                              // keeps it a focused flow with no chat floating over
                              // it. (Analytics is not a rail section — it opens from
                              // the top-right cluster.)
                              // Not drawn while the Courses list is hidden for a
                              // managed student: the courses below are the
                              // whole list (managed-accounts.instructions.md).
                              // Its place stays, so the courses keep theirs and
                              // are not rebuilt, losing focus, when the status
                              // arrives.
                              hideCoursesList
                                  ? const SizedBox.shrink()
                                  : NaviRailItem(
                                      isSelected: isCourseFind,
                                      icon: Icon(
                                        Icons.map_outlined,
                                        size: smallIconWidth,
                                      ),
                                      selectedIcon: Icon(
                                        Icons.map,
                                        size: smallIconWidth,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                      ),
                                      onTap: () {
                                        context.go(
                                          WorkspaceNav.openAddCourse(state.uri),
                                        );
                                      },
                                      toolTip: L10n.of(context).courses,
                                      tutorialTargetId:
                                          TutorialTargetIds.navCourses,
                                      naviRailWidth: naviRailWidth,
                                    ),
                              // A plain Column, NOT a nested ListView: a
                              // shrink-wrapped inner list is always fully laid
                              // out (zero scroll extent of its own) yet still
                              // claims vertical drags that start on a course
                              // avatar — on touch devices the drag rubber-bands
                              // against nothing and the rail never scrolls. The
                              // outer ListView is the rail's one scrollable.
                              // Tab mirrors the screen reader: World, Chats and
                              // Courses are stops of their own, then the joined
                              // courses are ONE stop with Up/Down inside (#8877).
                              // Tab lands on the open course, else the first.
                              Semantics(
                                label: L10n.of(context).joinedCourseListLabel,
                                child: RovingFocusGroup(
                                  ids: [for (final space in courses) space.id],
                                  selectedId:
                                      section == AppSection.courses && !hubOpen
                                      ? activeSpaceId
                                      : null,
                                  child: Column(
                                    children: [
                                      // 4. The course spaces you're in, in the
                                      // Courses hub's order (#9207).
                                      for (final (i, space) in courses.indexed)
                                        _SpaceItem(
                                          space: space,
                                          unreadRooms: unreadRooms,
                                          iconWidth: largeIconWidth,
                                          naviRailWidth: naviRailWidth,
                                          // Highlight the course avatar only while the course
                                          // IS the open section — not merely because `?c=`
                                          // persists under a chat/room or under the Courses
                                          // hub (routing decision 5, #8605).
                                          selected:
                                              section == AppSection.courses &&
                                              !hubOpen &&
                                              activeSpaceId == space.id,
                                          isCoursesTourTarget:
                                              hideCoursesList && i == 0,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpaceItem extends StatelessWidget {
  final Room space;

  /// The client-wide unread rooms, narrowed here to this course's children.
  final List<Room> unreadRooms;
  final double iconWidth;
  final double naviRailWidth;
  final bool selected;

  /// The app tour's Courses step points here: the first course while the
  /// Courses item is hidden, so the step has something to show.
  final bool isCoursesTourTarget;

  const _SpaceItem({
    required this.space,
    required this.unreadRooms,
    required this.iconWidth,
    required this.naviRailWidth,
    required this.selected,
    required this.isCoursesTourTarget,
  });

  Future<void> _onTapSpace(BuildContext context) async {
    final uri = GoRouterState.of(context).uri;
    // Joining rebuilds the rail, so [context] is likely unmounted once the
    // join lands (CLIENT-EX3): what follows it runs off the router instead.
    final router = GoRouter.of(context);
    final client = Matrix.of(context).client;
    final membership = space.membership;

    if (!{Membership.invite, Membership.leave}.contains(membership)) {
      // Like a cluster open, a rail course open lands focus on the course
      // panel that mounts (routing.instructions.md, "Every panel is a named
      // group to assistive tech").
      PanelEntryIntent.instance.arm();
      context.go(
        // A left-nav click replaces the open left panels rather than stacking
        // beside them (drop any open room/section). See routing.instructions.md.
        // No section param even for a knock-badged course: knocks surface in
        // the Catch up card at the top of the page (#8357), which a
        // scroll-to-Chats would skip right past.
        WorkspaceNav.openCourseSection(uri, space.id, keepRoom: false),
      );
      return;
    }

    final joinResp = space.membership == Membership.invite
        ? await SpaceTapUtil.onInviteTap(context, space)
        : await SpaceTapUtil.autoJoin(context, space);

    if (joinResp == null) return;
    final joinedRoom = client.getRoomById(joinResp.roomId);
    if (joinedRoom == null) return;

    final handler = JoinRoomAnalyticsAccessHandler(joinResp, joinedRoom);
    final joinedRoomId = await handler.handle(
      router.routerDelegate.navigatorKey.currentContext ?? context,
    );

    PanelEntryIntent.instance.arm();
    router.go(
      WorkspaceNav.openCourseSection(uri, joinedRoomId, keepRoom: false),
    );
    return;
  }

  @override
  Widget build(BuildContext context) {
    final displayname = space.getLocalizedDisplayname(
      MatrixLocals(L10n.of(context)),
    );
    // The builder loads the member list (admins only) and rebuilds on member
    // changes, so the knock badge appears when someone knocks and clears the
    // moment the admin accepts/denies (#8139).
    return KnockingUsersBuilder(
      room: space,
      builder: (context, knockingUsers) => NaviRailItem(
        toolTip: displayname,
        rovingId: space.id,
        isSelected: selected,
        borderRadius: BorderRadius.circular(0),
        // The avatar is an opaque banner, so InkWell's behind-the-child focus
        // highlight is imperceptible on it — wear the explicit gold ring
        // instead, traced along the avatar's own MapClipper silhouette (a
        // circle floats over the notched banner and reads as stray arcs)
        // (#8724). The transparent section glyphs above keep the ink tint.
        focusRingShape: const MapBorder(),
        onTap: () => _onTapSpace(context),
        icon: CourseAvatar(
          avatar: space.avatar,
          courseId: space.coursePlan?.uuid,
          displayname: displayname,
          size: iconWidth,
          unreadCoursePingEvent: space.unreadCoursePingEvent,
          unreadRooms: space.spaceChildrenAmong(unreadRooms),
          invite: space.membership == .invite,
          hasKnockingUsers: knockingUsers.isNotEmpty,
        ),
        naviRailWidth: naviRailWidth,
        // Only with no invitation waiting, so the first course is a joined
        // one.
        tutorialTargetId: isCoursesTourTarget
            ? TutorialTargetIds.navCourses
            : null,
      ),
    );
  }
}
