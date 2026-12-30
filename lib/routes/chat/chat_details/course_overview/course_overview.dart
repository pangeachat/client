import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/navigation/mission_pick.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/content_creator_chip.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_catch_up.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_chats_preview.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_creator_row.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_participants_preview.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_button.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header_handoff.dart';
import 'package:fluffychat/routes/chat/chat_details/room_details_buttons.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/courses/course_info_chip_widget.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_complete_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objective_stars.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objectives_view.dart';

/// The single scrollable course page (#8357, replacing the tab row): Course
/// plan / Chats / Participants / More as divider-separated sections, each with
/// its highlight inline and a link to its full subpage. The Catch up rows
/// (a course ping, analytics-access requests, requests to join) ride at the
/// top and self-hide when empty. A section in the course token's param scrolls the
/// page to that section.
class CourseOverview extends StatefulWidget {
  final SpaceDetailsController controller;
  final Room room;

  /// The More section's settings rows, as `courseSettingsButtons` lists them.
  /// The section shows only the enabled rows inline; the All settings subpage
  /// shows every row in the list (#8578).
  final List<ButtonDetails> moreButtons;

  /// Opens the invite flow — the Participants section header's action.
  final VoidCallback onInvite;

  /// The section from the course token to scroll to, or null for the page top.
  final SpaceSettingsTabs? initialSection;

  const CourseOverview({
    required this.controller,
    required this.room,
    required this.moreButtons,
    required this.onInvite,
    this.initialSection,
    super.key,
  });

  @override
  State<CourseOverview> createState() => _CourseOverviewState();
}

class _CourseOverviewState extends State<CourseOverview> {
  /// The Mission the Learning Objective section shows, picked from the
  /// stars; null shows the resolver's current Mission. It rides the URL
  /// (`?mission=`) so the collapsed header and the course map show the same
  /// Mission.
  String? get _selectedMissionId =>
      MissionPick.shown(GoRouterState.of(context).uri);

  void _selectMission(String missionId) => MissionPick.pick(context, missionId);

  void _onMissionPick() {
    if (mounted) setState(() {});
  }

  final ScrollController _scrollController = ScrollController();

  final Map<SpaceSettingsTabs, GlobalKey> _sectionKeys = {
    SpaceSettingsTabs.course: GlobalKey(),
    SpaceSettingsTabs.chat: GlobalKey(),
    SpaceSettingsTabs.participants: GlobalKey(),
    SpaceSettingsTabs.more: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    MissionPick.listenable.addListener(_onMissionPick);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSection(widget.initialSection),
    );
  }

  @override
  void didUpdateWidget(covariant CourseOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSection != oldWidget.initialSection) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToSection(widget.initialSection),
      );
    }
  }

  @override
  void dispose() {
    MissionPick.listenable.removeListener(_onMissionPick);
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToSection(SpaceSettingsTabs? section) {
    final sectionContext = _sectionKeys[section]?.currentContext;
    if (sectionContext == null) return;
    Scrollable.ensureVisible(
      sectionContext,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _openSubpage(SpaceSettingsTabs section) {
    // The subpage is a different course token, so the panel is rebuilt and
    // takes the pressed "See all" with it; the subpage that mounts lands focus
    // on its own group (routing.instructions.md, "Every panel is a named group
    // to assistive tech").
    PanelEntryIntent.instance.armForSwap();
    context.go(
      WorkspaceNav.openCourseTab(
        GoRouterState.of(context).uri,
        tab: section,
        expanded: true,
      ),
    );
  }

  /// Scroll the page from a mouse wheel anywhere over the panel — the gaps
  /// between rows are hit-transparent and this panel floats over the world
  /// map, so an unclaimed wheel would zoom the map instead (the same claim the
  /// full course plan makes — see [CourseObjectivesList]).
  void _claimVerticalScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    if (!_scrollController.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      resolved as PointerScrollEvent;
      final position = _scrollController.position;
      // Below full height the phone's sheet owns the wheel: it moves the
      // sheet and the page stays put ([MobileNavWidget]'s scroll physics say
      // so). The wheel is still claimed, so the map doesn't zoom.
      if (!position.physics.shouldAcceptUserOffset(position)) return;
      final target = (position.pixels + resolved.scrollDelta.dy).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _scrollController.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerSignal: _claimVerticalScroll,
      child: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Each section pads itself rather than the page: to
            // [SpaceDetailsContent.contentPadding], the edge its list tiles'
            // icons start at, or, for the tiles themselves, to
            // [SpaceDetailsContent.sectionPadding].
            Padding(
              padding: SpaceDetailsContent.contentPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The course description leads the page (#8357 review
                  // feedback). The language and level chips show only until
                  // the viewer has joined: a member chose the course knowing
                  // both, and the line crowded the top of the page. No
                  // activity count (#9390): beside the star total below it
                  // read as a completion requirement.
                  // It helps someone decide whether to join, so it leads only
                  // until then; a member finds it in More.
                  if (room.topic.isNotEmpty &&
                      room.membership != Membership.join)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12.0),
                      // Shown whole, however long: it scrolls with the page.
                      child: Text(
                        room.topic,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (room.coursePlan != null &&
                      room.membership != Membership.join)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12.0),
                      child: CourseInfoChips(
                        room.coursePlan!.uuid,
                        courseRoomId: room.id,
                        showActivityCount: false,
                        fontSize: Theme.of(
                          context,
                        ).textTheme.bodySmall?.fontSize,
                        iconSize: 12.0,
                      ),
                    ),
                  CourseCatchUp(room: room),
                ],
              ),
            ),
            // Sections are set apart by space, not divider lines.
            const SizedBox(height: 8.0),
            Padding(
              padding: SpaceDetailsContent.contentPadding,
              child: Column(
                key: _sectionKeys[SpaceSettingsTabs.course],
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.controller.objectivesProvider.questLoader,
                      widget.controller.objectivesProvider.progression,
                      // The course page stashes a ping asynchronously (it
                      // reads the timeline), usually after this first builds.
                      CoursePingBadgeCache.instance,
                    ]),
                    builder: (context, _) {
                      final provider = widget.controller.objectivesProvider;
                      // The Mission on show: the one picked from the stars
                      // (while the plan still has it), else the current one.
                      final group =
                          provider.objectiveGroup(_selectedMissionId) ??
                          provider.currentObjectiveGroup;
                      final complete =
                          group == null && provider.isCourseComplete;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The section is the learner's CURRENT Mission
                          // (#9437): under the section's heading, the
                          // Mission stars, then the Mission card and the
                          // activities that satisfy it. The full plan, for
                          // reading the course's shape, is behind the
                          // heading's expand button.
                          // Grown in after the low panel, which has no
                          // heading, so the stars don't jump.
                          CourseSectionHeaderHandoff(
                            shown: true,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                bottom: CourseItineraryHeader.gap,
                              ),
                              child: CourseItineraryHeader(
                                onExpand: () =>
                                    _openSubpage(SpaceSettingsTabs.course),
                              ),
                            ),
                          ),
                          CourseObjectiveStars(
                            objectivesProvider: provider,
                            onSelectMission: _selectMission,
                            selectedMissionId: _selectedMissionId,
                          ),
                          // While the plan loads there are no stars yet: the
                          // placeholder below draws them and this gap.
                          if (provider.filteredObjectiveGroups.isNotEmpty)
                            const SizedBox(height: 8.0),
                          if (complete)
                            CourseCompleteCard(
                              objectiveCount: provider.objectiveCount,
                            )
                          else ...[
                            // The Mission card (statement, XP bar and the
                            // Mission's activities), with a pinged
                            // activity's badge on its card.
                            CourseObjectivesList(
                              room: room,
                              shrinkWrap: true,
                              suggestedOnly: true,
                              missionId: group?.objective.id,
                              rowEdgeBleed:
                                  SpaceDetailsContent.contentPadding.start,
                              objectivesProvider: provider,
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: CourseSectionHeader.sectionGap),
            // Participants sits above Chats.
            Padding(
              padding: SpaceDetailsContent.contentPadding,
              child: Column(
                key: _sectionKeys[SpaceSettingsTabs.participants],
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The preview owns this section's header: whether it
                  // offers "See all" turns on what the full page holds beyond
                  // the preview, which only the preview knows (#8578, #8744,
                  // #9212).
                  CourseParticipantsPreview(
                    room: room,
                    onShowAll: () =>
                        _openSubpage(SpaceSettingsTabs.participants),
                    onInvite: widget.onInvite,
                  ),
                ],
              ),
            ),
            const SizedBox(height: CourseSectionHeader.sectionGap),
            // The preview owns this section, its header and trailing gap
            // included: whether it shows at all, and whether it offers its
            // expand button, turns on counts only the preview has (#9183).
            CourseChatsPreview(
              key: _sectionKeys[SpaceSettingsTabs.chat],
              room: room,
              onShowAll: () => _openSubpage(SpaceSettingsTabs.chat),
              onCreateChat: widget.controller.addGroupChat,
            ),
            Padding(
              padding: SpaceDetailsContent.sectionPadding,
              child: Column(
                key: _sectionKeys[SpaceSettingsTabs.more],
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The link shows only when grayed-out rows exist
                  // (non-admins) — for admins the inline list IS the full
                  // list, so the subpage adds nothing (#8578).
                  // The heading starts where the tiles' icons under it do.
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: SpaceDetailsContent.tileContentInset,
                    ),
                    child: CourseSectionHeader(
                      title: SpaceSettingsTabs.more.title(context),
                      icon: Icons.settings_outlined,
                      actions: [
                        if (widget.moreButtons.any(
                          (b) => b.visible && !b.enabled,
                        ))
                          CourseSectionButton(
                            section: SpaceSettingsTabs.more.title(context),
                            onPressed: () =>
                                _openSubpage(SpaceSettingsTabs.more),
                          ),
                      ],
                    ),
                  ),
                  // Who made the course, then what its teacher says about it:
                  // the lines here that describe the course rather than offer
                  // a control over it (#8819). Blank for a course whose quest
                  // records no owner, never Pangea's name over someone else's
                  // work.
                  CourseCreatorRow(
                    questLoader:
                        widget.controller.objectivesProvider.questLoader,
                  ),
                  if (room.topic.isNotEmpty &&
                      room.membership == Membership.join)
                    // A list tile like the credit's "Created by" above it.
                    ListTile(
                      leading: const Icon(
                        Icons.notes_outlined,
                        size: ContentCreatorChip.tileAvatarSize,
                      ),
                      title: Text(
                        L10n.of(context).courseDesc,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      // Shown whole, however long.
                      subtitle: Text(
                        room.topic,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: SpaceDetailsContent.tileContentInset,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  // Only the settings this user can act on show inline; the
                  // full list, grayed-out rows included, lives on the All
                  // settings subpage.
                  CourseSettingsButtonList(
                    buttons: widget.moreButtons
                        .where((b) => b.enabled)
                        .toList(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The course settings rows — shared by the More section's inline list (the
/// settings enabled for this user) and the All settings subpage (every row,
/// admin-only ones grayed out for non-admins) (#8578).
class CourseSettingsButtonList extends StatelessWidget {
  final List<ButtonDetails> buttons;

  const CourseSettingsButtonList({required this.buttons, super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: buttons.where((b) => b.visible).map((b) {
        final title = Text(b.title, style: textTheme.bodyMedium);
        final subtitle = b.description != null
            ? Text(b.description!, style: textTheme.bodySmall)
            : null;
        return Opacity(
          opacity: b.enabled ? 1.0 : 0.5,
          child: b.isToggle
              ? SwitchListTile(
                  title: title,
                  subtitle: subtitle,
                  secondary: b.icon,
                  value: b.value,
                  onChanged: b.enabled ? (value) => b.onPressed?.call() : null,
                  activeThumbColor: Theme.of(context).pangea.successFixedDim,
                  // The section already carries the page inset, so the tile
                  // keeps just enough of its own to breathe against the
                  // hover surface's edge; compact so the settings read as
                  // one tight list.
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: SpaceDetailsContent.tileContentInset,
                  ),
                  visualDensity: VisualDensity.compact,
                )
              : ListTile(
                  title: title,
                  subtitle: subtitle,
                  leading: b.icon,
                  onTap: b.enabled ? () => b.onPressed?.call() : null,
                  trailing: b.trailing,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: SpaceDetailsContent.tileContentInset,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
        );
      }).toList(),
    );
  }
}
