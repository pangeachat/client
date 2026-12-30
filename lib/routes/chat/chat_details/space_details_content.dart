import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/features/navigation/mission_pick.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/chat_details/course_header_actions.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_overview.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header_handoff.dart';
import 'package:fluffychat/routes/chat/chat_details/course_participants_page.dart';
import 'package:fluffychat/routes/chat/chat_details/delete_space_dialog.dart';
import 'package:fluffychat/routes/chat/chat_details/room_details_buttons.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat_list/course_chats_page.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objective_stars.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objectives_view.dart';
import 'package:fluffychat/routes/courses/course_objectives/empty_course_plan_view.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/world/left_panel/course_card_reveal.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_close_button.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/layouts/cavity_controls.dart';

/// The course page's sections (the retired tab row's identities, kept as the
/// URL vocabulary): a section name in the course token scrolls the single page
/// to that section; `<section>/all` pushes its full subpage. `analytics` is
/// retired from the UI (#7709 — the admin dashboard owns course analytics) but
/// stays parseable so inbound links degrade to the page top.
enum SpaceSettingsTabs {
  chat,
  course,
  participants,
  analytics,
  more;

  static SpaceSettingsTabs? fromString(String value) {
    return SpaceSettingsTabs.values.firstWhereOrNull((e) => e.name == value);
  }

  /// The section's display title — the pushed subpage's header title, and the
  /// course page's section header wherever the two say the same thing, so
  /// they can't drift. The one section they don't share is the course plan:
  /// its subpage is the plan, while the course page heads that section
  /// "Activities" after the row it actually shows (#8744).
  String title(BuildContext context) => switch (this) {
    SpaceSettingsTabs.course => L10n.of(context).coursePlan,
    SpaceSettingsTabs.chat => L10n.of(context).chats,
    SpaceSettingsTabs.participants => L10n.of(context).participants,
    _ => L10n.of(context).more,
  };
}

/// The course card's render-state dispatcher. Each state is its own widget,
/// in precedence order: the compact peek (just the progress bar) wins over
/// everything, then a pushed section subpage ([_CourseSectionSubpage]), then
/// the full card ([_CourseCardBody]). Titles and the close control live in
/// [SpaceDetailsHeader], above this body.
class SpaceDetailsContent extends StatelessWidget {
  final SpaceDetailsController controller;
  final Room room;

  const SpaceDetailsContent(this.controller, this.room, {super.key});

  /// Where a section's list tiles start: the edge of their hover surface.
  /// Sections apply it individually, the page itself carries no horizontal
  /// padding (#8357 design).
  static const EdgeInsetsDirectional sectionPadding =
      EdgeInsetsDirectional.only(
        start: _contentStart - tileContentInset,
        end: PanelHeader.contentInset - tileContentInset,
      );

  /// Where a section's content starts: under the right edge of its heading's
  /// icon, which itself sits under the header's close control.
  static const double _contentStart =
      PanelHeader.contentInset + CourseSectionHeader.iconSize;

  /// A list tile's own inset, from its hover surface's edge to its icon or
  /// avatar.
  static const double tileContentInset = 8.0;

  /// The one leading edge everything in the card's sections shares: where a
  /// list tile's icon or avatar starts ([sectionPadding] plus
  /// [tileContentInset]). Headings, the stars, the Can-Do's line and bar,
  /// the activity row's first card and the first participant all start here.
  ///
  /// It is the header's own glyph inset ([PanelHeader.contentInset]), so the
  /// header's close control, each section's heading icon and each tile's
  /// icon sit on one line, and so do the trailing glyphs on the other side.
  ///
  /// A section's heading hangs its icon to the start of this edge
  /// ([CourseSectionHeader]), so the content lines up with the icon's far
  /// side and the heading's title.
  static const EdgeInsetsDirectional contentPadding =
      EdgeInsetsDirectional.only(
        start: _contentStart,
        end: PanelHeader.contentInset,
      );

  /// The gap between the card's header and its body. The wide context bar
  /// restates it above its progress bar, so the card's reveal starts
  /// pixel-for-pixel where the bar ends ([CourseContextBar.height], #8866).
  static const double bodyTopInset = 8.0;

  /// Below this incoming BODY height (the card minus its header) the course
  /// card renders only the Mission stars — the collapsed mobile peek (the
  /// nav cavity clips there). It clears the stars and the name under them
  /// ([CourseItineraryPeek.heightOf]) with their insets at every text
  /// size, so it does not grow with the text: grown, it passed the body of a
  /// fully expanded sheet on a short phone, which then never left the peek.
  /// The wide card only dips under it mid-reveal, where the cross-fade below
  /// decides instead. See [build].
  @visibleForTesting
  static const double compactCardMaxHeight = 186.0;

  @override
  Widget build(BuildContext context) {
    final section = controller.expandedSection;
    final Widget page = section != null
        ? _CourseSectionSubpage(controller, room, section)
        : _CourseCardBody(controller, room);
    final peek = CoursePeekProgressBar(
      objectivesProvider: controller.objectivesProvider,
    );

    // Inside the wide card's reveal (#8866) the page and the peek cross-fade
    // with the card's height instead of swapping at a height threshold: the
    // swap popped the progress bar between its two positions in the last
    // frames of a collapse. At the bar's height only the peek shows — the
    // bar's own body — and at the slot only the page; the peek is never
    // interactive.
    final reveal = CourseCardReveal.progressOf(context);
    if (reveal != null) {
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          FadeTransition(opacity: reveal, child: page),
          // The bar sets its peek directly under the header, with no body
          // inset, so the fading peek sits there too: the bar then takes
          // over without the stars stepping up at the last frame.
          Positioned(
            top: -bodyTopInset,
            left: 0.0,
            right: 0.0,
            child: FadeTransition(
              opacity: ReverseAnimation(reveal),
              child: IgnorePointer(child: peek),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The collapsed mobile peek gives the card just enough height for the
        // header + progress bar and the nav cavity clips there. A section
        // subpage can't shrink into that short box (it overflows), so compact
        // outranks the subpage token; the sections slide in when the learner
        // drags the sheet up (#7597).
        final compact =
            constraints.maxHeight.isFinite &&
            constraints.maxHeight < compactCardMaxHeight;
        return compact
            ? CourseCollapsedPeek(
                room: room,
                objectivesProvider: controller.objectivesProvider,
              )
            : page;
      },
    );
  }
}

/// The course card's header — the shared [PanelHeader] chrome, so the card's
/// spacing and left-aligned title can't drift from the other workspace panels
/// (the chat list, settings). The panel's close control rides at the leading
/// edge — X/← for the card, and, because `<section>/all` reads as pushed from
/// the token, a pop-one-level ← titled with the section on its subpage (the
/// close-affordance rule, routing.instructions.md). On wide the card's header
/// is itself a tap target for the collapse, mirroring the context bar's
/// whole-surface tap that reopens it (#8909).
class SpaceDetailsHeader extends StatelessWidget {
  final SpaceDetailsController controller;
  final Room room;

  const SpaceDetailsHeader(this.controller, this.room, {super.key});

  @override
  Widget build(BuildContext context) {
    final leading =
        controller.widget.embeddedCloseButton ?? const SizedBox.shrink();
    final section = controller.expandedSection;
    if (section != null) {
      // Breadcrumb: only the course title truncates, so the subpage's own
      // name is always fully visible.
      return PanelHeader(
        leading: leading,
        title: section.title(context),
        titleWidget: Row(
          children: [
            Flexible(
              child: Text(
                room.getLocalizedDisplayname(MatrixLocals(L10n.of(context))),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Text(' > '),
            Text(section.title(context)),
          ],
        ),
      );
    }
    // The card's one control, the chevron, rides the trailing edge after the
    // actions on every width, in the open card and the context bar alike, so
    // the control stays put while the card grows and shrinks (#8866).
    final wide = FluffyThemes.isColumnMode(context);
    final header = PanelHeader(
      // An X at the leading edge leaves the course for home (the map with no
      // course selected). A full-size target, so its glyph sits at
      // [PanelHeader.contentInset], over each section heading's icon.
      leading: IconButton(
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        icon: const Icon(Icons.close),
        onPressed: () => context.go(PRoutes.world),
      ),
      title: room.getLocalizedDisplayname(MatrixLocals(L10n.of(context))),
      // A size above the section headings, so the course's name reads as the
      // page's title.
      titleWidget: Text(
        room.getLocalizedDisplayname(MatrixLocals(L10n.of(context))),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Shared with the map's course context bar, which is this header
          // with the panel closed (#8736).
          CourseHeaderActions(
            room: room,
            objectivesProvider: controller.objectivesProvider,
            // Focusing the map also collapses the panel, so the map it
            // focused is in view: the phone's sheet drops to its peek, the
            // wide card shrinks to its bar.
            beforeFocus: () async {
              final cavity = CavityControls.maybeOf(context);
              if (cavity != null) {
                if (cavity.expanded?.value ?? false) {
                  cavity.toggleCollapse?.call();
                }
                return;
              }
              final close = controller.widget.embeddedCloseButton;
              if (close is LeftPanelCloseButton) {
                await close.collapseToBar(context);
              }
            },
          ),
          // In one column the sheet moves by drag and scroll, so only the
          // wide layout keeps the chevron.
          if (wide) leading,
        ],
      ),
    );
    // The bar reopens the card on a tap anywhere but its actions, so on wide
    // the open card's header collapses it the same way — one surface
    // toggling, not a whole-surface tap one way and a single glyph the other
    // (#8909). It runs the chevron's own collapse (shrink to the bar, then
    // drop the token). Pointer-only: excluded from semantics and traversal so
    // the chevron stays the card's one announced, focusable control and the
    // tree gains no second "Collapse" node; the actions and the chevron are
    // descendants, so they keep winning their own taps.
    final closeControl = controller.widget.embeddedCloseButton;
    if (!wide || closeControl is! LeftPanelCloseButton) return header;
    return InkWell(
      onTap: () => closeControl.collapseToBar(context),
      excludeFromSemantics: true,
      canRequestFocus: false,
      child: header,
    );
  }
}

/// The course's collapsed states' body, the phone's low panel and the wide
/// context bar alike: [CourseItineraryPeek]. A tap on a star picks that
/// Mission for the course card and the map (`?mission=`, #9420).
class CoursePeekProgressBar extends StatelessWidget {
  final QuestObjectivesLoader objectivesProvider;

  /// See [CourseItineraryPeek.takesOverFromPage].
  final bool takesOverFromPage;

  const CoursePeekProgressBar({
    required this.objectivesProvider,
    this.takesOverFromPage = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) => CourseItineraryPeek(
    objectivesProvider: objectivesProvider,
    takesOverFromPage: takesOverFromPage,
  );
}

/// The collapsed course's body: the top of the open course page down to the
/// Can-Do's progress bar, built from the same widgets so the collapsed and
/// open states look alike. The stars, the Can-Do's dates and name, and its
/// bar, with no section heading.
class CourseItineraryPeek extends StatelessWidget {
  final QuestObjectivesLoader objectivesProvider;

  /// True in the phone's low panel, which replaces the open page in place:
  /// the page's section heading shrinks away here, so the stars slide up to
  /// their place and don't jump ([CourseSectionHeaderHandoff]).
  final bool takesOverFromPage;

  const CourseItineraryPeek({
    required this.objectivesProvider,
    this.takesOverFromPage = false,
    super.key,
  });

  /// The stars' slot, the gap under them, the Can-Do's line, and its bar
  /// inside its tap padding. Anything taller, an open note or a statement
  /// that wraps, is clipped.
  static const double height =
      ObjectiveStarRow.slotHeight +
      _starsGap +
      MissionCardSkeleton.statementRowHeight +
      MissionXpBar.height +
      2 * _barTapPadding;

  static const double _starsGap = 8.0;
  static const double _barTapPadding = 8.0;

  /// [height] at the device's text size: the Can-Do's line grows with it.
  static double heightOf(BuildContext context) =>
      height + MissionCard.statementTextGrowth(context);

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    return SizedBox(
      height: heightOf(context),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 0.0,
          maxHeight: double.infinity,
          child: Padding(
            padding: SpaceDetailsContent.contentPadding,
            child: ListenableBuilder(
              listenable: Listenable.merge([
                objectivesProvider.questLoader,
                objectivesProvider.progression,
                MissionPick.listenable,
              ]),
              builder: (context, _) {
                // Still loading: the same pieces, empty, where they will be,
                // so the bar never reads as an empty course.
                if (objectivesProvider.questLoader.value
                    case AsyncIdle() || AsyncLoading()) {
                  return const MissionCardSkeleton(activities: false);
                }
                final selected = MissionPick.shown(uri);
                final group =
                    objectivesProvider.objectiveGroup(selected) ??
                    objectivesProvider.currentObjectiveGroup;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (takesOverFromPage)
                      const CourseSectionHeaderHandoff(
                        shown: false,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: CourseItineraryHeader.gap,
                          ),
                          child: CourseItineraryHeader(onExpand: null),
                        ),
                      ),
                    CourseObjectiveStars(
                      objectivesProvider: objectivesProvider,
                      selectedMissionId: selected,
                      onSelectMission: (missionId) =>
                          MissionPick.pick(context, missionId),
                    ),
                    const SizedBox(height: _starsGap),
                    // The Can-Do's line and bar are shown, not worked: a
                    // press on them opens the course, as anywhere on the bar.
                    if (group != null)
                      IgnorePointer(
                        // Off the keyboard's path too, which IgnorePointer
                        // alone leaves it on. Read out as the Can-Do's
                        // statement, not as a button: here it opens nothing.
                        child: ExcludeFocus(
                          child: Semantics(
                            container: true,
                            label: group.objective.objective,
                            child: ExcludeSemantics(
                              child: MissionCard(
                                group: group,
                                progress: objectivesProvider.missionProgress(
                                  group.objective.id,
                                ),
                                loading: objectivesProvider.progressLoading,
                                showNoteToggle: false,
                                singleLineStatement: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The course card's body in its low phone panel: the Can-Do stars, or while
/// there are none to draw, what the page would show in their place. Without it
/// a course that failed to load opened as a blank panel (client#9828).
class CourseCollapsedPeek extends StatelessWidget {
  final Room room;
  final QuestObjectivesLoader objectivesProvider;

  const CourseCollapsedPeek({
    required this.room,
    required this.objectivesProvider,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: objectivesProvider.questLoader,
    builder: (context, state, _) => switch (state) {
      AsyncError(:final error) => CourseLoadErrorView(
        error,
        room: room,
        objectivesProvider: objectivesProvider,
        compact: true,
      ),
      // The loaded peek's pieces, empty, where it will put them. Cut off at
      // the panel's edge like the loaded peek is: a sideways phone, or a
      // sheet under the keyboard, leaves less than its height.
      AsyncIdle() || AsyncLoading() => const ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.topStart,
          minHeight: 0.0,
          maxHeight: double.infinity,
          child: Padding(
            padding: SpaceDetailsContent.contentPadding,
            child: MissionCardSkeleton(activities: false),
          ),
        ),
      ),
      AsyncLoaded() when objectivesProvider.filteredObjectiveGroups.isEmpty =>
        const SingleChildScrollView(child: EmptyCoursePlanView()),
      AsyncLoaded() => CoursePeekProgressBar(
        objectivesProvider: objectivesProvider,
        takesOverFromPage: true,
      ),
    },
  );
}

/// The full course card: the single scrollable sections page.
class _CourseCardBody extends StatelessWidget {
  final SpaceDetailsController controller;
  final Room room;

  const _CourseCardBody(this.controller, this.room);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: FluffyThemes.isColumnMode(context) ? 12.0 : 4.0,
      ),
      child: CourseSettingsButtonsBuilder(
        controller: controller,
        room: room,
        builder: (context, buttons) => CourseOverview(
          controller: controller,
          room: room,
          moreButtons: buttons,
          onInvite: controller.openInvite,
          initialSection: controller.widget.activeTab,
        ),
      ),
    );
  }
}

/// Builds [courseSettingsButtons] for [room], and again whenever the managed
/// status arrives or changes: whether Leave is offered depends on it
/// ([ProtectedCourseRoom.offersLeave]).
class CourseSettingsButtonsBuilder extends StatelessWidget {
  final SpaceDetailsController controller;
  final Room room;
  final Widget Function(BuildContext context, List<ButtonDetails> buttons)
  builder;

  const CourseSettingsButtonsBuilder({
    required this.controller,
    required this.room,
    required this.builder,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ProtectedCourseStatusStore.instance,
    builder: (context, _) =>
        builder(context, courseSettingsButtons(context, controller, room)),
  );
}

/// The More section's settings rows. The course page shows only the rows
/// enabled for this user; the All settings subpage shows every row listed
/// here, with admin-only ones disabled (not hidden) for non-admins (#8578).
/// Rows that do not apply are left out of both, such as Leave where the app
/// does not offer it ([ProtectedCourseRoom.offersLeave]).
@visibleForTesting
List<ButtonDetails> courseSettingsButtons(
  BuildContext context,
  SpaceDetailsController controller,
  Room room,
) {
  final L10n l10n = L10n.of(context);
  return [
    ButtonDetails(
      title: l10n.editCourse,
      description: l10n.editCourseDesc,
      icon: const Icon(Icons.edit_outlined, size: 30.0),
      onPressed: () => controller.openCoursePage(RoomSubpageEnum.edit),
      enabled: room.isRoomAdmin,
    ),
    ButtonDetails(
      title: l10n.changeCourse,
      description: l10n.changeCourseDesc,
      icon: const Icon(Icons.assignment_outlined, size: 30.0),
      onPressed: () => controller.openCoursePage(RoomSubpageEnum.addcourse),
      enabled: room.isRoomAdmin,
    ),
    // XP per objective is set in the admin dashboard, from presets; the
    // client only reads the course's setting (org admin-dash doc).
    // Whether students must share analytics to join is set when the course
    // is created, and changed in the admin dashboard (admin-dash#652).
    ButtonDetails(
      title: l10n.permissions,
      description: l10n.permissionsDesc,
      icon: const Icon(Icons.edit_attributes_outlined, size: 30.0),
      onPressed: () => controller.openCoursePage(RoomSubpageEnum.permissions),
      enabled: room.isRoomAdmin,
    ),
    ButtonDetails(
      title: l10n.whoCanJoin,
      description: room.isProtectedCourse
          ? l10n.courseAccessProtected
          : controller.courseAccess?.label(l10n),
      icon: Icon(
        room.isProtectedCourse
            ? Icons.shield_outlined
            : controller.courseAccess?.icon ?? Icons.shield_outlined,
        size: 30.0,
      ),
      onPressed: controller.chooseCourseAccess,
      enabled: room.isRoomAdmin && room.spaceParents.isEmpty,
    ),
    if (room.offersLeave)
      ButtonDetails(
        title: l10n.leave,
        description: l10n.leaveDesc,
        icon: const Icon(Icons.logout_outlined, size: 30.0),
        onPressed: controller.leaveCourse,
        enabled: room.membership == Membership.join,
      ),
    ButtonDetails(
      title: l10n.delete,
      description: l10n.deleteDesc,
      icon: const Icon(Icons.delete_outline, size: 30.0),
      onPressed: () => DeleteSpaceDialog.show(room, context),
      // Only the course's highest power level (its owner) may delete it.
      enabled: room.isRoomAdmin && room.holdsHighestPowerLevel,
    ),
  ];
}

/// A section's full subpage, pushed within the card (`<section>/all` in the
/// course token): the full course plan, the complete chat list, the full
/// participant list, or the full settings list. Its back control and section title are
/// the card's header ([SpaceDetailsHeader]) — this body renders no navigation
/// of its own.
class _CourseSectionSubpage extends StatelessWidget {
  final SpaceDetailsController controller;
  final Room room;
  final SpaceSettingsTabs section;

  const _CourseSectionSubpage(this.controller, this.room, this.section);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: SpaceDetailsContent.sectionPadding,
      child: switch (section) {
        SpaceSettingsTabs.course => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // No star row above the plan (#9559): each Mission's own
            // header carries its progress, the current Mission and the
            // class location, and stars here only looked tappable.
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  controller.objectivesProvider.questLoader,
                  controller.objectivesProvider.progression,
                ]),
                builder: (context, _) => CourseObjectivesList(
                  room: room,
                  collapsibleMissions: true,
                  objectivesProvider: controller.objectivesProvider,
                ),
              ),
            ),
          ],
        ),
        SpaceSettingsTabs.chat => CourseChats(
          room.id,
          activeChat: null,
          client: room.client,
        ),
        SpaceSettingsTabs.more => SingleChildScrollView(
          child: CourseSettingsButtonsBuilder(
            controller: controller,
            room: room,
            builder: (context, buttons) =>
                CourseSettingsButtonList(buttons: buttons),
          ),
        ),
        _ => SingleChildScrollView(
          child: Column(
            children: [
              const InstructionsInlineTooltip(
                instructionsEnum: InstructionsEnum.courseParticipantTooltip,
                padding: EdgeInsets.only(bottom: 16.0),
              ),
              CourseParticipantsPage(room: room),
            ],
          ),
        ),
      },
    );
  }
}
