import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/room_close_location.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/content_creator_chip.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_rating_meter.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_bottom_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_state_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_start_hero.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_context_menu_action.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat_list/chat_list.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';

// The close-only-this-room-token location moved to the navigation layer
// (`roomTokenCloseLocation`) once leaving a chat needed the same semantic
// (#7561); the activity plan's close (#7156) reads it from there.

/// Below this body height the start page is at its mobile minimized rest and
/// renders only the header + info row + CTA — the scroll content is dropped
/// until the sheet is dragged/tapped up. It sits above the body of the tallest
/// minimized sheet ([ActivitySheetCtaHeight.maxSheetHeight]) and below
/// where the full layout's footer still fits beside the info row, so neither
/// layout overflows mid-drag. The app is portrait-only, so a full sheet always
/// clears it.
///
/// Dropping the content, as the course card's compact peek does
/// (`_kCompactCardMaxHeight`), is what spares the sheet any scroll-versus-grow
/// coordination: with nothing to scroll at the minimized rest, an upward drag
/// can only grow the sheet, and the content mounts and scrolls once it is
/// full. See activity-start-page.instructions.md, "The sheet and its
/// container".
const double kActivityCompactMaxHeight = 340.0;

class ActivitySessionStartView extends StatelessWidget {
  final ActivitySessionStartState controller;
  final ActivitySessionStateController sessionController;

  const ActivitySessionStartView(
    this.controller, {
    super.key,
    required this.sessionController,
  });

  String? _archivedRoomName(BuildContext context) {
    if (!controller.isArchived) return null;
    return controller.activityRoom?.getLocalizedDisplayname(
      MatrixLocals(L10n.of(context)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder(
      stream: Matrix.of(context).client.onRoomState.stream
          .where((update) => update.roomId == controller.widget.roomId)
          .rateLimit(const Duration(seconds: 1)),
      builder: (context, snapshot) {
        final activity = controller.activity;

        // The activity plan's close depends on whether a course is still scoped
        // (`?m=course:`) — the plan's contextual parent. Opened from the course
        // card's activity list, the scope survives (the card dropped its own
        // `left=course` but kept the filter), so the plan is the card's child and
        // its control is a back-arrow that reopens the card. Opened from a map pin,
        // the pin handler drops the scope, so the plan is parentless and its
        // control is an X that dismisses to the map. The standalone `/<activityId>`
        // route (not embedded) pops or falls back to the world map. No entry flag
        // is needed: surviving scope IS the discriminator. See
        // `routing.instructions.md`.
        final uri = GoRouter.of(context).routeInformationProvider.value.uri;
        final embedded = parseOpenPanels(
          uri,
        ).left.any((t) => t.type == PanelTypesEnum.activity);
        final courseScoped = activeSpaceIdFor(uri) != null;

        return Scaffold(
          appBar: AppBar(
            scrolledUnderElevation: FluffyThemes.isColumnMode(context)
                ? 0.0
                : null,
            leadingWidth: 52.0,
            // With no plan, an archived session falls back to the room name —
            // it was set from the plan's title at room creation.
            title: (activity?.title ?? _archivedRoomName(context)) == null
                ? null
                : Text(
                    activity?.title ?? _archivedRoomName(context)!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FluffyThemes.isColumnMode(context)
                        ? theme.textTheme.titleLarge
                        : theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                  ),
            centerTitle: false,
            titleSpacing: 4,
            leading: ValueListenableBuilder<VoidCallback?>(
              valueListenable: controller.stepBack,
              // A step in (the level choice), back goes back that step; only
              // the first step leaves the page.
              builder: (context, stepBack, leave) => stepBack == null
                  ? leave!
                  : Padding(
                      padding: const EdgeInsets.only(left: 4.0),
                      child: Center(
                        child: IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: stepBack,
                        ),
                      ),
                    ),
              child: Padding(
                padding: const EdgeInsets.only(left: 4.0),
                child: Center(
                  child:
                      (embedded &&
                          controller.widget.roomId != null &&
                          activityInfoFor(uri)?.fromJoinList == true)
                      // A session viewed from the join list → back to the list.
                      ? IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: controller.backToJoinList,
                        )
                      : (embedded && courseScoped)
                      // Course still scoped → back-arrow reopens the course card.
                      ? IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () =>
                              NavigationUtil.backFromActivityPlan(context),
                        )
                      : embedded
                      // Unscoped (pin entry) → X dismisses to the map.
                      ? IconButton(
                          tooltip: L10n.of(context).close,
                          icon: const Icon(Icons.close),
                          onPressed: () => GoRouter.of(
                            context,
                          ).go(WorkspaceNav.dropActivityOverlay(uri)),
                        )
                      // Opened as a room/session token (the chat list / a left
                      // panel): drop ONLY that token so the rest of the workspace
                      // — notably the chat list — survives (#7156). The standalone
                      // `/<activityId>` route has no such token: it is the bottom
                      // of the stack, so pop, or fall back to the home map.
                      : IconButton(
                          tooltip: L10n.of(context).close,
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            final close = roomTokenCloseLocation(
                              uri,
                              controller.widget.roomId,
                            );
                            if (close != null) {
                              // A session the course card opened reopens the
                              // card, which claims focus (#9632).
                              if (closeReopensCourseCard(uri, close)) {
                                PanelEntryIntent.instance.armForSwap();
                              }
                              GoRouter.of(context).go(close);
                            } else if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            } else {
                              GoRouter.of(context).go(PRoutes.world);
                            }
                          },
                        ),
                ),
              ),
            ),
            actions: [
              // While a confirmed session waits to fill, the "…" menu takes
              // share's place at every size, so nobody confuses sharing the
              // activity with inviting people into the room. See
              // activity-start-page.instructions.md, "The waiting room".
              if (controller.activityRoom case final room?
                  when controller.isPendingSession)
                _WaitingRoomMenuButton(room, page: controller)
              // Share sits in the app bar, left of focus, at every size.
              else
                IconButton(
                  tooltip: L10n.of(context).share,
                  icon: const Icon(Icons.share_outlined),
                  onPressed: controller.copyActivityLink,
                ),
              // The one camera path that zooms (#7616): selection only pans,
              // so this button zoom+pans the map to the activity's pin.
              IconButton(
                tooltip: L10n.of(context).focusOnMap,
                icon: const Icon(Icons.my_location),
                onPressed: MapCameraFocusRequests.request,
              ),
            ],
          ),
          body: _withActivityCall(
            controller,
            controller.loading
                ? const Center(child: CircularProgressIndicator.adaptive())
                // Transient fetch failure — an error, never the archived view or
                // the "no longer supported" notice: the fallback ladder in
                // activity-start-page.instructions.md, "When the activity can't
                // be fetched", engages only on a confirmed 404; no retry button.
                : controller.error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: ErrorIndicator(
                        message: L10n.of(context).activityLoadFailed,
                        error: controller.error,
                      ),
                    ),
                  )
                // Confirmed removed, with a session and no plan recoverable from
                // its room state: archived body from role/goal state alone.
                // Without a session there is nothing to build it from, so a
                // removed activity falls through to not-found (#7918).
                : activity == null && controller.isArchived
                ? _ArchivedSessionFallbackBody(controller)
                : activity == null
                ? Center(
                    child: ErrorIndicator(
                      message: L10n.of(context).activityNotFound,
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final compact =
                          constraints.maxHeight.isFinite &&
                          constraints.maxHeight < kActivityCompactMaxHeight;
                      // No scroll content at this rest, so fill the short sheet and
                      // space the info row and CTA evenly down it — the slack reads
                      // as breathing room rather than a gap under the CTA. The
                      // sheet grows to the CTA height the page measures, but for
                      // the frame before it does (or at a very large text size)
                      // the CTA clips at the bottom instead of overflowing. The
                      // scroll view never scrolls, so an upward drag still grows
                      // the sheet.
                      if (compact) {
                        return SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _ActivityStartInfoRow(activity: activity),
                                ActivitySessionButtons(
                                  controller: controller,
                                  sessionController: sessionController,
                                  compact: true,
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          _ActivityStartInfoRow(activity: activity),
                          Expanded(
                            child: SingleChildScrollView(
                              controller: controller.scrollController,
                              child: Column(
                                children: [
                                  ActivityStartHero(
                                    key: controller.heroKey,
                                    controller: controller,
                                    sessionController: sessionController,
                                    activity: activity,
                                  ),
                                  if (sessionController.showDescriptionSection)
                                    Center(
                                      child: Container(
                                        constraints: const BoxConstraints(
                                          maxWidth: 600.0,
                                        ),
                                        padding: const EdgeInsets.fromLTRB(
                                          16.0,
                                          50.0,
                                          16.0,
                                          0.0,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          spacing: 12.0,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Expanded(
                                                  child: Linkify(
                                                    text: activity.description,
                                                    options:
                                                        const LinkifyOptions(
                                                          humanize: false,
                                                        ),
                                                    useMouseRegion: true,
                                                    style: theme
                                                        .textTheme
                                                        .bodyLarge,
                                                    linkStyle: theme
                                                        .textTheme
                                                        .bodyLarge
                                                        ?.copyWith(
                                                          color: theme
                                                              .colorScheme
                                                              .primary,
                                                          decoration:
                                                              TextDecoration
                                                                  .underline,
                                                          decorationColor: theme
                                                              .colorScheme
                                                              .primary,
                                                        ),
                                                    onOpen: (link) =>
                                                        UrlLauncher(
                                                          context,
                                                          link.url,
                                                        ).launchUrl(),
                                                  ),
                                                ),
                                                // The flag rides the top-right of
                                                // the text content at every size:
                                                // out of the buttons, which hold
                                                // only the choices, and on the
                                                // main page alone, since the
                                                // Completed subpage has no
                                                // description to anchor it.
                                                IconButton(
                                                  tooltip: L10n.of(
                                                    context,
                                                  ).feedbackButton,
                                                  icon: const Icon(
                                                    Icons.flag_outlined,
                                                  ),
                                                  onPressed: controller
                                                      .submitActivityFeedback,
                                                ),
                                              ],
                                            ),
                                            if (activity.vocab.isNotEmpty)
                                              ActivityVocabWidget(
                                                key: ValueKey(
                                                  'activity-start-vocab-${activity.activityId}',
                                                ),
                                                vocab: activity.vocab,
                                                langCode:
                                                    activity.req.targetLanguage,
                                                targetId:
                                                    'activity-start-vocab',
                                                usedVocab: null,
                                                activityLangCode:
                                                    activity.req.targetLanguage,
                                                // The start page precedes the
                                                // session room, so a chip tapped
                                                // here belongs to no room at all.
                                                roomId: null,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Container(
                                    constraints: const BoxConstraints(
                                      maxWidth: 600.0,
                                    ),
                                    padding: const EdgeInsets.all(12.0),
                                    child: ActivitySessionBottomContent(
                                      sessionController,
                                      openSessionsTargetId:
                                          controller.openSessionsTargetId,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          ActivitySessionButtons(
                            controller: controller,
                            sessionController: sessionController,
                          ),
                        ],
                      );
                    },
                  ),
          ),
        );
      },
    );
  }
}

/// The waiting-room "…" menu in the app bar: the same actions the session's
/// chat-list row offers, from the same list, surfaced while a confirmed session
/// waits to fill. It carries none of the chat header's extras: invite is
/// already a waiting-room button, and there is no chat yet to search. See
/// activity-start-page.instructions.md, "The waiting room".
class _WaitingRoomMenuButton extends StatelessWidget {
  final Room room;

  /// The start page this menu sits on. A leave or delete closes the panel
  /// from the page, not from this button: when the leave lands in sync, the
  /// page is no longer a waiting room and removes the button (#9417).
  final ActivitySessionStartState page;

  const _WaitingRoomMenuButton(this.room, {required this.page});

  @override
  Widget build(BuildContext context) {
    final space = room.pangeaSpaceParents.firstOrNull;
    return PopupMenuButton<ChatContextAction>(
      tooltip: L10n.of(context).moreOptions,
      itemBuilder: (itemContext) => chatContextMenuItems(
        itemContext,
        room: room,
        space: space,
        source: ChatMenuSource.startPage,
      ),
      onSelected: (action) => handleChatContextAction(
        action,
        context: context,
        outerContext: page.context,
        room: room,
        space: space,
        source: ChatMenuSource.startPage,
      ),
    );
  }
}

/// The always-visible second row under the title: who made the activity and
/// its at-a-glance facts (L2, level, participant count, rating). It sits above
/// the scrollable body so a map explorer sees the essentials without expanding
/// the sheet. The creator is the plan's own owner — Pangea's name and logo
/// only for content Pangea genuinely owns ([ContentCreatorChip]), never for a
/// teacher's. See activity-start-page.instructions.md, "The top of the page".
class _ActivityStartInfoRow extends StatelessWidget {
  final ActivityPlanModel activity;

  const _ActivityStartInfoRow({required this.activity});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final language = PLanguageStore.byLangCode(activity.req.targetLanguage);
    final onVariant = theme.colorScheme.onSurfaceVariant;

    return Container(
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(12.0, 0.0, 8.0, 8.0),
      child: Row(
        children: [
          // An activity whose read path carries no owner credits nobody: the
          // chip collapses and the Expanded keeps the facts to the right in
          // place, rather than crediting Pangea for someone else's work.
          Expanded(child: ContentCreatorChip(ownerId: activity.ownerId)),
          const SizedBox(width: 8.0),
          // Never empty: the flag when the language resolves to one, else a
          // langcode chip (shared with the analytics cluster's flag). Doubles
          // as the switch to that language when it isn't the learner's
          // target (activity-start-page.instructions.md, "The top of the
          // page").
          ContextLanguageSwitchTarget(
            contentLanguage: language,
            builder: (context, canSwitch) => LanguageFlagChip(
              language: language,
              langCode: activity.req.targetLanguage,
              width: 24.0,
              height: 18.0,
              fontSize: 12.0,
              radius: 3.0,
              borderWidth: 1.0,
              alwaysShowCode: false,
              tintColor: canSwitch ? theme.pangea.warningGraphic : null,
            ),
          ),
          const SizedBox(width: 12.0),
          _IconLabel(
            icon: Icons.school_outlined,
            label: activity.req.cefrLevel.string,
            color: onVariant,
          ),
          if (activity.activityMode.showsPlayerCount) ...[
            const SizedBox(width: 12.0),
            _IconLabel(
              icon: Icons.group_outlined,
              label: '${activity.req.numberOfParticipants}',
              color: onVariant,
            ),
          ],
          const SizedBox(width: 8.0),
          ActivityRatingMeter(
            average: activity.ratingAverage,
            count: activity.ratingCount,
          ),
        ],
      ),
    );
  }
}

/// A compact icon + text pair for the info row's level and participant facts.
class _IconLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _IconLabel({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18.0, color: color),
        const SizedBox(width: 4.0),
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
        ),
      ],
    );
  }
}

/// Archived body for a removed activity with no plan recoverable from room
/// state (the last rung of the fallback ladder in
/// activity-start-page.instructions.md, "When the activity can't be
/// fetched"): the "no longer supported" notice, plus whatever the room itself
/// holds —
/// each recorded role's occupant, role name, earned star count, and finished
/// status — so past progress stays reviewable.
class _ArchivedSessionFallbackBody extends StatelessWidget {
  final ActivitySessionStartState controller;

  const _ArchivedSessionFallbackBody(this.controller);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final room = controller.activityRoom;
    // All recorded roles — not just currently-joined members — so a learner
    // who left the room still shows in the review.
    final seats = room?.activityRoles?.roles.entries.toList() ?? [];
    final awards = room?.orchestratorAwardedGoals;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600.0),
        child: ListView(
          padding: const EdgeInsets.all(24.0),
          shrinkWrap: true,
          children: [
            Icon(
              Icons.inventory_2_outlined,
              size: 48.0,
              color: theme.colorScheme.secondary,
            ),
            const SizedBox(height: 16.0),
            Text(
              L10n.of(context).activityNoLongerSupported,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 16.0),
            // This rung has no CTA footer to hang the leave action off, so the
            // way out sits with the notice that explains why there is no way
            // forward (#8064).
            if (controller.canLeaveArchivedSession) ...[
              ActivitySessionCTAButton(
                L10n.of(context).leave,
                controller.leaveSession,
              ),
              const SizedBox(height: 16.0),
            ],
            ...seats.map((seat) {
              final role = seat.value;
              final user = room!.unsafeGetUserFromMemoryOrFallback(role.userId);
              // Awards are filed per role in a roleplay, per seat in a
              // discussion (`participant:<user id>`).
              final awardKey = room.activityMode == ActivityMode.discussion
                  ? seat.key
                  : role.id;
              final stars = awards?.awards[awardKey]?.length ?? 0;
              return ListTile(
                leading: Avatar(
                  mxContent: user.avatarUrl,
                  name: user.localizedDisplayname(L10n.of(context)),
                  userId: role.userId,
                ),
                title: Text(user.localizedDisplayname(L10n.of(context))),
                subtitle: role.role == null ? null : Text(role.role!),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4.0,
                  children: [
                    if (stars > 0) ...[
                      const GoalDiamond(earned: true, size: 18.0),
                      Text('$stars'),
                    ],
                    if (role.isFinished)
                      const Padding(
                        padding: EdgeInsets.only(left: 8.0),
                        child: Icon(Icons.check_circle_outline, size: 18.0),
                      ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// [body] with a call played for this session over it, below the page's
/// title bar, as a DM call sits in its chat under the chat's app bar.
Widget _withActivityCall(ActivitySessionStartState controller, Widget body) {
  final roomId = controller.widget.roomId;
  if (roomId == null) return body;
  return Stack(
    // Fills the body's space whether or not a call is showing.
    fit: StackFit.expand,
    children: [
      body,
      ChatCallHost(roomId: roomId),
    ],
  );
}
