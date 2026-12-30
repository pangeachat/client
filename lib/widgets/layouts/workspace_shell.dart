import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;

import 'package:badges/badges.dart' show BadgePosition;
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/attention_badges/course_number_badge.dart';
import 'package:fluffychat/features/attention_badges/course_number_builder.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/dm_invite/dm_invite_ferry_consumer.dart';
import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/navigation/panel_focus.dart';
import 'package:fluffychat/features/navigation/panel_registry.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/notifications/notifications_prompt.dart';
import 'package:fluffychat/features/protected_courses/courses_list_client_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_consumer.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcer.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/course_avatar.dart';
import 'package:fluffychat/pangea/extensions/friend_dm_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/extensions/unread_rooms_client_extension.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/pangea/spaces/course_role_filter.dart';
import 'package:fluffychat/routes/chat_list/dm_list_tile.dart';
import 'package:fluffychat/routes/chat_list/friend_dm_prompt.dart';
import 'package:fluffychat/routes/courses/add_course_options.dart';
import 'package:fluffychat/routes/courses/own/course_creation_settings_widget.dart';
import 'package:fluffychat/routes/onboarding/teacher_language_prompt.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_prompt.dart';
import 'package:fluffychat/routes/settings/settings_learning/user_type_prompt.dart';
import 'package:fluffychat/routes/world/course_context_bar.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_courses_list_view.dart';
import 'package:fluffychat/routes/world/left_panel/workspace_left_panel.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/mobile_course_map_notice.dart';
import 'package:fluffychat/routes/world/mobile_search_bar.dart';
import 'package:fluffychat/routes/world/panel_card.dart';
import 'package:fluffychat/routes/world/right_panel/workspace_right_panel.dart';
import 'package:fluffychat/routes/world/workspace_dock.dart';
import 'package:fluffychat/routes/world/world_analytics_bar.dart';
import 'package:fluffychat/routes/world/world_map.dart';
import 'package:fluffychat/routes/world/world_map_mobile_filters.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'package:fluffychat/routes/world/world_user_cluster.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/layouts/left_panel_layer.dart';
import 'package:fluffychat/widgets/layouts/mobile_course_slot.dart';
import 'package:fluffychat/widgets/layouts/mobile_nav_widget.dart';
import 'package:fluffychat/widgets/layouts/navigation_extras_extension.dart';
import 'package:fluffychat/widgets/layouts/panel_allocator.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/navigation_rail.dart';
import 'package:fluffychat/widgets/unread_rooms_badge.dart';

/// One persistent world-map element for the whole app shell (world_v2 map
/// architecture). The GlobalKey preserves the map's State — tiles, camera,
/// pins — even if this shell page is rebuilt or remounted across navigation,
/// so sections open *over* the map instead of refreshing it.
///
/// The map survives only while this shell stays mounted: routing through a
/// non-shell top-level page (login, onboarding, logs) tears it down, so auth
/// and error flows are the only legitimate exits. Every overlay sizes to what
/// it draws; one stretched to the full shell paints over and hides the whole
/// map (a bug we hit on web).
final GlobalKey _persistentWorldMapKey = GlobalKey(debugLabel: 'worldMap');

/// Preserves the top-right cluster's State (counts, level, stream subs) across
/// shell rebuilds, like the persistent map — so it does not re-fetch on nav.
final GlobalKey _userClusterKey = GlobalKey(debugLabel: 'worldUserCluster');

/// Per-room GlobalKeys for left-column chat panels, keyed by room id **only**
/// (never eventId, unlike `chat.dart`'s `ChatPageWithRoom` key). A live room's
/// `ChatController` — its timeline, choreographer, and subscriptions — survives
/// a slot *reposition* as the `?left=` list grows or shrinks (a sibling panel
/// opens/closes), because the shell reparents the same element rather than
/// remounting it. Keyed by room means navigating to a *different* room remounts
/// (correct: new timeline), while moving the *same* room repositions.
///
/// A `room` is a **child** in the navigation tree (the chat list's detail), and
/// the allocator only ever folds a **parent** behind its child — so a live room
/// is never folded out of the layout (its master, the chat list, folds first)
/// and, being the leaf, is the focus in single-column mode. The session
/// therefore survives every relayout, fold included. See `routing.instructions.md`.
final Map<String, GlobalKey> _leftRoomKeys = {};
GlobalKey _roomKeyFor(String roomId) => _leftRoomKeys.putIfAbsent(
  roomId,
  () => GlobalKey(debugLabel: 'leftRoom:$roomId'),
);

/// Narrow (single-pane) focus recency: the visible compact pane is the
/// most-recently-opened one (the back-stack top), per Material 3 / Flutter
/// adaptive guidance — NOT raw priority, which made opening a low-priority panel
/// over a live room a visible no-op. The allocator falls back to the navigation
/// tree's leaf rule when there is no recency (a cold link). Ephemeral view state,
/// deliberately OUTSIDE the URL: a width change must not reshuffle panes or add
/// history. Module-level so it survives shell rebuilds. Synced once per build by
/// [_ShellLayout.resolve]. See `routing.instructions.md`.
final List<String> _paneRecency = <String>[];

/// The course panel's slot height at its floor: the context bar inside its
/// [PanelCard] margins. The slot is drawn at exactly this height, and the map
/// treats exactly this band as covered (#9291).
double _courseFloorSlotHeight(BuildContext context) =>
    CourseContextBar.heightOf(context) + PanelCard.margin.vertical;

/// Whether the previous shell build showed the wide course context bar — a
/// `?c=` course with no course card drawn. A course card appearing right
/// after it grows out of the bar ([CourseCardReveal], #8866); one appearing
/// from anywhere else (a cold load, the Courses hub) has no bar to grow from,
/// and a remount that merely swaps the card's section must not replay the
/// grow. Ephemeral view state like [_paneRecency], synced once per build by
/// [_ShellLayout.resolve].
bool _courseBarWasShowing = false;

/// The stable recency identity of an open panel — its *family instance*, not its
/// current page. Navigating WITHIN a panel changes the token string but must NOT
/// change which panel is the recency focus (a within-panel move is a push on the
/// panel's own stack, not a fresh open; see `routing.instructions.md`), so the
/// key deliberately ignores the parts of the token that a within-panel
/// navigation rewrites:
///
///  - The family is the **root of the navigation tree** ([PanelDef.parent]
///    chain): a `settingspage` detail keys as its `settings` master, a
///    `vocab`/`grammar` construct as its `analytics` summary, a `coursepage` as
///    its `course` card — so opening/paging a detail off a master keeps the
///    master's recency slot instead of demoting an unrelated open popup.
///  - The instance is the family root's **identity**: a `room`/`session` is
///    keyed by its bare room id (the `<id>/subpage` push is stripped, mirroring
///    the URL parser's dedup), so two different rooms stay distinct while a
///    room → members push keeps one slot. A singleton family (settings,
///    analytics, course — whose live identity is the `?m=` filter, not the tab
///    param) keys on the root type alone, so a tab/page switch reuses its slot.
///
/// This is the one fix point for #7104 ("open tabs switching places"): the
/// allocator's Tier-2 collapse and narrow-mode focus both read the recency-derived
/// `focusHint`, so keying recency on stable identity stops a within-panel
/// navigation from stealing focus and evicting the other column's popup.
String _recencyKey(PanelToken token) {
  // Walk to the navigation-tree root so a detail inherits its master's slot.
  var def = token.type.def;
  var rootType = token.type;
  // Bounded by the registry depth (two generations today); guard against a
  // malformed cyclic/self parent just in case.
  final seen = <PanelTypesEnum>{rootType};
  while (def.parent != null && seen.add(def.parent!)) {
    rootType = def.parent!;
    def = rootType.def;
  }
  // A room/session instance is its bare room id; the rest is a pushed sub-page.
  // A `room` keeps its OWN type as the root (its parent `chats` is the list, a
  // separate panel), so this branch is reached with the original type.
  final type = token.type;
  final param = token.param;
  if (type.isRoomPanel && param is RoomTokenParam) {
    return '${type.name}:${param.id}';
  }
  // Every other family (settings/analytics/course/chats/addcourse/practice/
  // review) is a singleton per column: key on the root type, so paging or
  // tab-switching within it reuses the one slot.
  return rootType.name;
}

/// The key a left panel's state is kept under: its token, or for an activity
/// its id alone, so the page stays up as a session starts or opens (#10120).
@visibleForTesting
String leftPanelKey(PanelToken token) => switch (token) {
  ActivityPanelToken(:final param?) => '${token.type.name}:${param.activityId}',
  _ => token.encode(),
};

/// A left panel's place in the shell's stack, kept under [leftPanelKey].
class LeftPanelSlot extends Positioned {
  LeftPanelSlot({
    required PanelToken token,
    super.top,
    super.bottom,
    super.height,
    super.left,
    super.width,
    required super.child,
  }) : super(key: ValueKey(leftPanelKey(token)));
}

/// Whether the narrow rail's 4th slot — the course shortcut — is showing the
/// surface the cavity currently hosts, which makes its tap the
/// tap-the-active-item TOGGLE rather than a navigation
/// (routing.instructions.md → Single-column bottom nav).
///
/// The slot resolves contextually, so "its own surface" does too:
///
/// - **A joined course** ([shortcutCourseId] non-null) — the shortcut is that
///   course's avatar, and its surface is that course's card: hosted exactly
///   when the cavity is a course panel under that course's context (#7537).
/// - **No joined courses** — the shortcut is the `+` add-course button, so its
///   surface is the add-course hub the Courses rail item ALSO opens. Without
///   this arm the shortcut re-issued a same-URL `setSection(addcourse)` — a
///   silent no-op — so the button neither opened nor closed the hub once it
///   was up, while the Courses item beside it toggled fine (#8098).
///
/// Pure so it is unit-tested directly, away from the shell's Matrix lookups.
@visibleForTesting
bool courseShortcutHostsCavity({
  required PanelToken? cavityToken,
  required String? shortcutCourseId,
  required String? activeSpaceId,
}) {
  if (cavityToken == null) return false;
  if (shortcutCourseId == null) {
    // The `+` slot: its surface is the add-course family, which is exactly what
    // `cavitySection` reports as the Courses rail item's own surface.
    return cavityToken.type.cavitySection == AppSection.courses;
  }
  return cavityToken.type.isCoursePanel && shortcutCourseId == activeSpaceId;
}

/// Whether the phone's bottom box carries a course map's empty-view card
/// ([MobileCourseMapNotice]) above it: under a course context, over the bare
/// map or the course's own sheet. With no search bar to hold the card there,
/// a learner whose course pins were all off screen or under the sheet was
/// told nothing (#10372). Not over any other sheet opened from the course: an
/// activity's is about that one pin, and the rest are not about the map.
/// Pure so it is unit-tested directly.
@visibleForTesting
bool showsCourseMapNotice({
  required PanelToken? cavityToken,
  required String? activeSpaceId,
}) =>
    activeSpaceId != null &&
    (cavityToken == null || cavityToken.type.isCoursePanel);

/// The part of the map's left overlay ([mapLeftOverlay]) that its cards and
/// mid pins keep clear of ([WorldMap.pinLeftOverlayWidth]): all of it while a
/// left panel is open in the [layout], and nothing while only the rail is drawn
/// there. The rail is a short bar that marks its own box ([WorkspaceDock]), so
/// pins may sit on the open map below it (#10319). A course resting as its
/// context bar ([courseBarShown]) is not an open panel: the map covers the
/// bar's own footprint instead (#9291). Pure so it is unit-tested directly.
@visibleForTesting
double mapPinLeftOverlayFor({
  required WorkspaceLayout layout,
  required double mapLeftOverlay,
  required bool courseBarShown,
}) => !courseBarShown && layout.left.any((slot) => slot.vis == PanelVis.full)
    ? mapLeftOverlay
    : 0.0;

/// Sync the back-stack [recency] against the currently open [allTokens] (merged
/// `[left…, right…]`, the allocator's entry order) and return the allocator
/// `focusHint` index, or null when nothing is open.
///
/// Recency is keyed on STABLE panel identity ([_recencyKey]) — the panel-family
/// instance, not the per-page token string — so navigating WITHIN a panel (a
/// settings menu → page, a room → members, a course tab switch, a vocab detail
/// off the analytics summary) reuses the panel's existing slot instead of
/// jumping to most-recent. Without this, navigating inside one popup stole the
/// back-stack top from an unrelated open popup, and the column-mode Tier-2
/// collapse then evicted that OTHER popup — so the two appeared to swap columns
/// (#7104). A genuinely new panel (a different room, the first detail of a
/// family) still mints a new key and is promoted as the user expects.
///
/// The recency-top key can match more than one open pane (a master and its
/// detail share a key, e.g. `course` + `coursepage`, `settings` + `settingspage`);
/// resolve to the **leaf** — the pane no other open pane names as parent — so the
/// just-opened detail wins focus over its master regardless of list order (a left
/// detail appends after its master; a right detail front-inserts). This mirrors
/// the allocator's own leaf rule. Mutates [recency] in place. Pure and
/// allocator-free so it is unit-tested directly. See `routing.instructions.md`.
@visibleForTesting
int? recencyFocusHint(List<PanelToken> allTokens, List<String> recency) {
  final paneKeys = [for (final t in allTokens) _recencyKey(t)];
  recency.removeWhere((id) => !paneKeys.contains(id));
  for (final id in paneKeys) {
    if (!recency.contains(id)) recency.add(id);
  }
  if (recency.isEmpty) return null;
  final topKey = recency.last;
  final matches = <int>[
    for (var i = 0; i < paneKeys.length; i++)
      if (paneKeys[i] == topKey) i,
  ];
  if (matches.isEmpty) return null;
  return matches.firstWhere(
    (i) => !allTokens.any((t) => t.type.def.parent == allTokens[i].type),
    orElse: () => matches.last,
  );
}

/// The world_v2 workspace shell: a single persistent [WorldMap] with the open
/// panels overlaid. Not "two columns" — it owns the map backdrop, the nav rail,
/// the top-right cluster, the center canvas/detail, AND both panel columns. Every
/// routing/layout fact comes from `route_facts.dart` (the single source).
/// Left- and right-column panels (the chat list, a room, a course; analytics, a
/// vocab/grammar detail, a completed-activity review) are named by the URL's
/// `?left=`/`?right=` lists and positioned by [PanelAllocator] — one shared
/// width budget so panels and the route-driven center detail tile without
/// overlap. See `routing.instructions.md`.
///
/// [build] is deliberately thin: it resolves every layout fact into one
/// immutable [_ShellLayout] bundle, schedules that frame's controller
/// side-effects, then assembles the [Stack] from the named `_…Layer` helpers
/// below — each of which reads only from the bundle. The dense derivation all
/// lives in [_ShellLayout.resolve].
/// One rank per workspace region, feeding BOTH orders a region has — the
/// screen-reader browse order (#8755) and the keyboard Tab order (#8810).
/// Reading order, not paint order: the nav rail first, then the open
/// panels, the top-right chrome, the map's search slot and zoom controls,
/// and the map — the backdrop everything overlays — last. Chosen in review.
/// See routing.instructions.md → Every panel is a named group.
///
/// The two orders are independent mechanisms that must not drift apart
/// again (#7219 ranked Tab map-second with the panels unordered while
/// #8757 keyed browse rail-first, so a keyboard user reached the panel
/// they had just opened on press ~14 and the rail last):
///
/// - [sortKey] orders the semantics tree only. It lives ON each region's
///   own labeled semantic container, not on a shell wrapper: a wrapper
///   annotation forms an extra unlabeled generic node around the region,
///   and VoiceOver applies its own ordering heuristics to exactly that
///   shape instead of following the DOM.
/// - [focusOrder] orders Tab, which Flutter routes through its own
///   traversal policy. It lives on the region's slot in the shell's ordered
///   [FocusTraversalGroup] (see [WorkspaceShell.build]).
class WorkspaceOrder {
  const WorkspaceOrder._(this._rank);

  /// One number, derived twice: the keys are cheap value objects, and a
  /// stored pair would be a second copy of the rank to keep in step.
  final double _rank;

  OrdinalSortKey get sortKey => OrdinalSortKey(_rank);
  NumericFocusOrder get focusOrder => NumericFocusOrder(_rank);

  static const rail = WorkspaceOrder._(1);
  static const leftPanels = WorkspaceOrder._(2);
  static const rightPanels = WorkspaceOrder._(3);
  static const cluster = WorkspaceOrder._(4);

  /// The map's search/context slot (and its empty-view card) reads after
  /// the cluster and before the map group. It is a separate top-level node,
  /// not a child of the map group, which is anchored to a right-edge strip
  /// for VoiceOver ordering (#8755, see WorldMapView.build); everything
  /// else on the map — pins, attribution, zoom controls — lives inside
  /// that group.
  static const mapChrome = WorkspaceOrder._(5);

  /// Tab only. The zoom controls are children of the map's semantic group,
  /// so they have no browse position of their own; the keyboard reaches
  /// them before the map's single stop (its Activities group —
  /// world-map.instructions.md → Keyboard access), leaving the map as the
  /// last stop before the cycle wraps back to the rail.
  static const mapControls = WorkspaceOrder._(6);
  static const map = WorkspaceOrder._(7);
}

class WorkspaceShell extends StatelessWidget {
  // #Pangea
  final GoRouterState state;
  // Pangea#
  final Widget sideView;

  const WorkspaceShell({
    super.key,
    // #Pangea
    required this.state,
    // Pangea#
    required this.sideView,
  });

  /// The column-mode reservation at the viewport's left edge: the rail pill's
  /// [_ShellLayout.chromeMargin] inset, its drawn width (the rail and its
  /// dock's border on each side), and one more margin before the panels.
  static const double railGutter =
      _ShellLayout.chromeMargin * 2 +
      _ShellLayout.railWidth +
      WorkspaceDock.borderWidth * 2;

  /// The mirror of [railGutter] at the right edge: the cluster's inset, its
  /// width, and one more margin before the panels, so a right panel sits as
  /// far from the cluster as a left panel from the rail (#9778).
  static const double clusterGutter =
      _ShellLayout.chromeMargin * 2 + WorldUserCluster.minWidth;

  /// How much of a phone's bottom edge the floating menu takes, its margin
  /// included, for what should leave it free.
  static const double phoneMenuReserve =
      MobileNavWidget.railRowHeight + _ShellLayout.chromeMargin;

  /// The workspace's own [ScaffoldMessenger], for a snackbar sent from above
  /// it, such as from the app's navigator (see [build]). Has no state while the
  /// workspace isn't mounted.
  static final messengerKey = GlobalKey<ScaffoldMessengerState>(
    debugLabel: 'workspaceMessenger',
  );

  @override
  Widget build(BuildContext context) {
    final l = _ShellLayout.resolve(context, state: state, sideView: sideView);
    l.scheduleControllers();

    return Semantics(
      label: L10n.of(context).home,
      // Container + explicit children, NOT a loose label: a label-only
      // Semantics over this multi-region subtree absorbs the regions' sort
      // keys and the browse order (#8755) silently reverts to geometry —
      // probe-bisected. As a proper boundary the regions keep their own
      // keyed nodes.
      container: true,
      explicitChildNodes: true,
      // A Scaffold registers with the NEAREST ScaffoldMessenger, so this one
      // owns every Scaffold in the workspace and the MaterialApp's own
      // messenger ends up with none. Anything pushed on the root navigator — a
      // `showDialog`, an overlay — therefore resolves `ScaffoldMessenger.of` to
      // that empty root messenger, and a snackbar sent to it asserts ("no
      // descendant Scaffolds to present to") rather than showing. Such a
      // surface captures its messenger from the context that OPENED it, below
      // this point (see `showGoalReportDialog`), or uses [messengerKey].
      child: ScaffoldMessenger(
        key: messengerKey,
        child: FocusTraversalGroup(
          // Tab order on the workspace: the [WorkspaceOrder] rank on each
          // region slot below — rail → open left panels → open right panels
          // → user cluster / analytics bar → the map's chrome and controls
          // → the map's own stop last (#7219, re-ranked to the browse order
          // in #8810). Several panels in one slot keep reading order.
          policy: OrderedTraversalPolicy(),
          child: Scaffold(
            // No bottomNavigationBar slot: the narrow chrome is the FLOATING nav
            // widget (rail + expandable cavity) stacked over the map below, so it
            // can grow upward and let the map show through around it. See
            // `routing.instructions.md` → Single-column bottom nav.
            // The persistent WorldMap stays full-bleed (edge to edge, behind the
            // status bar) as the base layer — routing.instructions.md. Only the
            // foreground chrome/panels sit inside the SafeArea below.
            body: Stack(
              fit: StackFit.expand,
              children: [
                /// Persistent world map — the base layer everything overlays. Overlays pad the
                /// camera so a course fit lands in the exposed area: left = rail + column +
                /// detail; right = the panel zone.
                FocusTraversalOrder(
                  order: WorkspaceOrder.map.focusOrder,
                  child: WorldMap(
                    key: _persistentWorldMapKey,
                    leftOverlayWidth: l.mapLeftOverlay,
                    pinLeftOverlayWidth: l.mapPinLeftOverlay,
                    rightOverlayWidth: l.allocation.mapRightOverlay,
                    bottomOverlayHeight: l.mapBottomOverlay,
                    courseBarRect: l.mapCourseBarRect,
                    availableVisibleMapWidth: l.availableVisibleMapWidth,
                    // The map's top-left slot carries the search overlay on the
                    // world map, and nothing at all under a `?c=` scope: the
                    // course names itself from its own panel in the left
                    // column, in either of its two states (#9037).
                    courseScopeSpaceId: activeSpaceIdFor(state.uri),
                    focus: mapFocusFor(state),
                  ),
                ),

                /// Headless: opens a DM invite link's DM once the shell is up
                /// (the invite route only caches + lands here — the map, not a
                /// blank page, is what a slow first sync shows). Zero-size; it
                /// is a shell resident so it exists exactly when logged in.
                DmInviteFerryConsumer(uri: state.uri),

                /// Headless: after sign-in, opens a ferried seat invitation
                /// and shows the outcome (SPEC §4 Student).
                PendingClaimsConsumer(uri: state.uri),

                /// Headless: tells an account once that it was given Pro,
                /// over the app, so never during onboarding.
                const ProGiftAnnouncer(),

                /// Headless: asks an account with no role for one, once the
                /// shell is up, so never during onboarding.
                const UserTypePrompt(),

                /// Headless: asks a learner whose notifications are off to
                /// turn them on, once the shell is up, so never during
                /// onboarding. Not in a browser.
                const NotificationsPrompt(),

                /// Headless: asks a teacher let in with no language for one,
                /// over the app, so never during onboarding.
                const TeacherLanguagePrompt(),

                /// Headless: a Protected course's graduation news and its ask
                /// to manage the account, once the shell is up.
                const ProtectedCoursePrompt(),

                /// Under a narrow full-screen surface (a live room / session,
                /// the DM picker) the only map left showing is the safe-area
                /// bands — the status bar's above its header, the home
                /// indicator's below its composer. Paint them in the
                /// surface's own colours so it reads edge to edge (#8879).
                /// The surface itself keeps the safe-area frame every panel
                /// has: its overlays (the message toolbar, word cards)
                /// position against that frame and the zero padding inside
                /// it, so handing it the insets instead moved every one of
                /// them.
                if (l.fullBleedFocus)
                  const Positioned.fill(child: _FullBleedBackdrop()),

                // Everything above the map respects the device safe area; the
                // map itself does not (it is full-bleed, see above).
                Positioned.fill(
                  child: SafeArea(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        /// The route canvas, as one stable child. ExcludeFocus
                        /// (#7219): the canvas is permanently offstage, but
                        /// Offstage does NOT remove its descendants from focus
                        /// traversal — without this, navigating fills the
                        /// canvas with invisible Tab stops and the visible
                        /// chrome (the map search bar) becomes practically
                        /// unreachable by keyboard.
                        Positioned(
                          left: l.leftInset,
                          top: 0,
                          bottom: 0,
                          right: 0,
                          width: null,
                          child: ExcludeFocus(
                            child: Offstage(child: l.canvasChild),
                          ),
                        ),

                        /// The narrow floating nav widget: the 4-item rail with the
                        /// expandable cavity above it hosting the focused section surface
                        /// (the chat list, the Courses hub, a course card) bare — the widget
                        /// is the card. Hidden while a map-pin preview sheet is open (the
                        /// map owns that selection; the notifier carries the signal up), and
                        /// entirely absent under a focused full-screen surface. See
                        /// `routing.instructions.md` → Single-column bottom nav.
                        if (l.navWidgetVisible)
                          ValueListenableBuilder<bool>(
                            valueListenable: WorldMapPinsManager.notifier,
                            builder: (context, pinSheetOpen, child) =>
                                pinSheetOpen ? const SizedBox.shrink() : child!,
                            child: FocusTraversalOrder(
                              order: WorkspaceOrder.rail.focusOrder,
                              child: _MobileNavLayer(
                                state: state,
                                layout: l,
                                screenPadding: MediaQuery.viewPaddingOf(
                                  context,
                                ),
                                // Only the keyboard's overlap BEYOND the bottom safe
                                // area (home indicator) should trim the cavity: once
                                // the keyboard covers that strip, the SafeArea stops
                                // reserving it and the bottom-anchored nav layer
                                // already drops by that much. Trimming by the raw
                                // inset would double-count it and settle the cavity
                                // top ~34pt low. Read above the Scaffold, where
                                // `viewInsets` is still intact (#7754).
                                keyboardInset:
                                    (MediaQuery.viewInsetsOf(context).bottom -
                                            MediaQuery.viewPaddingOf(
                                              context,
                                            ).bottom)
                                        .clamp(0.0, double.infinity),
                              ),
                            ),
                          ),

                        /// The nav rail must size to its content, NOT fill the Stack: this Stack is
                        /// StackFit.expand, which forces non-positioned children to full size — and the
                        /// rail's root (opaque-canvas) Material would then paint over the entire
                        /// persistent map below it (blank map; mobile was fine because the rail is
                        /// `SizedBox.shrink` there). Align tops it left at its natural size so the map
                        /// stays full-bleed behind it.
                        Align(
                          alignment: Alignment.topLeft,
                          child: Padding(
                            padding: const EdgeInsets.all(
                              _ShellLayout.chromeMargin,
                            ),
                            child: FocusTraversalOrder(
                              order: WorkspaceOrder.rail.focusOrder,
                              child: SpacesNavigationRail(
                                state: state,
                                showNavRail: l.navRail,
                                naviRailWidth: _ShellLayout.railWidth,
                                activeSpaceId: activeSpaceIdFor(state.uri),
                              ),
                            ),
                          ),
                        ),

                        /// Left-column panels (the chat list, a live room, a course, the
                        /// settings/profile menu) from `?left=`, each at its allocator slot. The
                        /// floating-card chrome AND margin live in [PanelCard] (inside
                        /// WorkspaceLeftPanel), shared with the right column and the center detail.
                        /// Keyed by token ([leftPanelKey]) so opening/closing a sibling panel doesn't
                        /// shift indices and remount this one; a `room` panel additionally carries a
                        /// roomId GlobalKey so its ChatController repositions rather than remounts when
                        /// the slot moves.
                        ...[
                          for (var i = 0; i < l.leftTokens.length; i++)
                            // Skip the cavity-hosted surface (the chat list, the Courses
                            // hub, a course card) — it renders inside the nav widget's
                            // cavity, not as a full-screen left panel (no double-render).
                            if (i != l.cavityIndex &&
                                l.allocation.left[i].vis != PanelVis.hidden)
                              LeftPanelSlot(
                                token: l.leftTokens[i],
                                // The narrow full-screen focus (a live room / session) is
                                // FULL-BLEED: no card chrome, top 0 of the safe area, and
                                // the shell paints the safe-area bands around it in its
                                // colours ([_ShellLayout.fullBleedFocus]; #7554, #8879).
                                // Column-mode / non-focused panels keep the card and
                                // respect the top inset so their close/back control
                                // clears the system top bar (#7143); PanelCard's 12px top
                                // margin aligns them with the top-right cluster.
                                top: 0,
                                // A panel at its FLOOR is only as tall as that
                                // floor. Stretching it to the column's height
                                // would leave a full-height transparent slab
                                // over the map: harmless to paint, but its
                                // semantics container covers the same rect, and
                                // on web that reads as a node sitting over the
                                // map's pins (#8903's failure mode). (#9037)
                                bottom: l.courseAtFloor && i == 0 ? null : 0,
                                height: l.courseAtFloor && i == 0
                                    ? _courseFloorSlotHeight(context)
                                    : null,
                                left: l.allocation.left[i].left,
                                width: l.allocation.left[i].width,
                                child: FocusTraversalOrder(
                                  order: WorkspaceOrder.leftPanels.focusOrder,
                                  child: LeftPanelLayer(
                                    token: l.leftTokens[i],
                                    state: state,
                                    foldedOver: l.allocation.left[i].foldedOver,
                                    getRoomKey: _roomKeyFor,
                                    bare:
                                        !l.isColumnMode &&
                                        l.allocation.left[i].vis ==
                                            PanelVis.full,
                                    // The course panel's floor state — the
                                    // context bar in the card's own slot
                                    // (#9037).
                                    atFloor: l.courseAtFloor && i == 0,
                                    revealFromBar: l.revealCoursePanel,
                                  ),
                                ),
                              ),
                        ],

                        /// Right-column panels (analytics summary, a vocab/grammar detail, a
                        /// completed-activity review) from `?right=`, each placed at its allocator
                        /// slot. The slots tile and never overlap by construction; a folded slot is
                        /// `hidden` (not drawn), its content one back-step away on the higher-priority
                        /// sibling that stayed.
                        ...[
                          for (var i = 0; i < l.rightTokens.length; i++)
                            if (l.allocation.right[i].vis != PanelVis.hidden)
                              Positioned(
                                // Keyed by token so a left-column open/close (which shifts sibling
                                // indices in this Stack) reconciles the right panel by identity, not
                                // position — otherwise its stateful content (analytics, a detail) would
                                // remount and re-fetch.
                                key: ValueKey(l.rightTokens[i].encode()),
                                // Respect the top safe-area inset so the close/back control clears the
                                // system top bar (#7143). On narrow the analytics bar heads the panel
                                // and stays visible at the top throughout, so the panel starts below
                                // it and covers the bottom nav completely (unlike the nav's own
                                // cavity, whose rail icons stay visible). It fills the width with no
                                // fixed cap; bound it if a large tablet ever stretches it awkwardly.
                                top: l.isColumnMode
                                    ? 0
                                    : _ShellLayout.analyticsBarAllowance,
                                bottom: 0,
                                left: l.allocation.right[i].left,
                                width: l.allocation.right[i].width,
                                child: FocusTraversalOrder(
                                  order: WorkspaceOrder.rightPanels.focusOrder,
                                  child: FocusTraversalGroup(
                                    policy: OrderedTraversalPolicy(),
                                    child: WorkspaceRightPanel(
                                      token: l.rightTokens[i],
                                      currentUri: state.uri,
                                      foldedOver:
                                          l.allocation.right[i].foldedOver,
                                    ),
                                  ),
                                ),
                              ),
                        ],

                        /// The right column's entry point. In column mode: the persistent
                        /// top-right vertical cluster, in [WorkspaceShell.clusterGutter].
                        /// On narrow: the horizontal ANALYTICS NAV BAR pinned to the top
                        /// safe area — full form only, on the surfaces where it IS
                        /// navigation (the map/cavity ground and the right panels it
                        /// heads). A full-screen chat hosts the avatar in its own app bar
                        /// instead, and a route-driven detail page shows nothing. See
                        /// `routing.instructions.md` → Single-column analytics nav bar.
                        if (l.isColumnMode && l.allocation.clusterVisible)
                          Positioned(
                            top: _ShellLayout.chromeMargin,
                            right: _ShellLayout.chromeMargin,
                            child: FocusTraversalOrder(
                              order: WorkspaceOrder.cluster.focusOrder,
                              // Its parts mark themselves as drawn over the
                              // map, so its pins keep clear of them.
                              child: WorldUserCluster(key: _userClusterKey),
                            ),
                          )
                        else if (l.analyticsBarVisible)
                          Positioned(
                            top: _ShellLayout.chromeMargin,
                            left: _ShellLayout.chromeMargin,
                            right: _ShellLayout.chromeMargin,
                            // Fades out while the activity plan sits at full,
                            // where the sheet grows over this band. Kept mounted
                            // (opacity, not swapped out) so the bar holds its
                            // state — counts, stream subs — across the toggle.
                            child: ValueListenableBuilder<bool>(
                              valueListenable: ActivitySheetFull.notifier,
                              builder: (context, activityFull, child) =>
                                  IgnorePointer(
                                    ignoring: activityFull,
                                    child: AnimatedOpacity(
                                      opacity: activityFull ? 0.0 : 1.0,
                                      duration: FluffyThemes.animationDuration,
                                      child: child,
                                    ),
                                  ),
                              child: FocusTraversalOrder(
                                order: WorkspaceOrder.cluster.focusOrder,
                                // Drawn over the map: its pill and avatar mark
                                // themselves, so the map's pins keep clear of
                                // them and not of the room beside them.
                                child: WorldAnalyticsBar(key: _userClusterKey),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The safe-area bands behind a narrow full-bleed surface
/// ([_ShellLayout.fullBleedFocus]): the status-bar band in the app bar's
/// colour (the surface's header sits right below it), everything else in the
/// scaffold's (the home-indicator band below its composer). Mounted
/// full-screen behind the shell's SafeArea layer, so only the bands show.
class _FullBleedBackdrop extends StatelessWidget {
  const _FullBleedBackdrop();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface,
      child: SafeArea(
        left: false,
        right: false,
        bottom: false,
        child: ColoredBox(
          color: theme.scaffoldBackgroundColor,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// The narrow floating nav widget layer: resolves the course-shortcut slot and
/// the cavity wiring from the current route, then mounts [MobileNavWidget]
/// with the floating search bar riding its `topAttachment` slot. Kept as its
/// own widget so the shell's `build` stays thin and the Matrix lookups
/// (joined courses, display names) run only when the layer shows.
class _MobileNavLayer extends StatefulWidget {
  final GoRouterState state;
  final _ShellLayout layout;
  final EdgeInsets screenPadding;

  /// Keyboard height, read above the Scaffold and forwarded to
  /// [MobileNavWidget] (see its `keyboardInset`). #7754.
  final double keyboardInset;
  const _MobileNavLayer({
    required this.state,
    required this.layout,
    required this.screenPadding,
    required this.keyboardInset,
  });

  @override
  State<_MobileNavLayer> createState() => _MobileNavLayerState();
}

class _MobileNavLayerState extends State<_MobileNavLayer> {
  /// Fit-height estimate inputs for the chats sheet: the cavity handle + the
  /// panel header row, and one two-line ChatListItem per visible chat.
  static const double _chatsSheetHeaderAllowance = 96.0;
  static const double _chatsSheetRowEstimate = 76.0;

  /// Fit-height estimate inputs for the Courses hub sheet: one course tile per
  /// joined course, or — when the learner is in no courses yet — the full
  /// add-course buttons block (the empty state). Reuses the shared cavity
  /// header allowance above.
  static const double _coursesSheetRowEstimate = 84.0;
  static const double _coursesSheetAddOptionsAllowance = 236.0;

  /// The hub's search bar and role filter pill rows, each with its 8px gap
  /// below, when the hub shows them (#9207).
  static const double _coursesSheetSearchBarEstimate = 64.0;
  static const double _coursesSheetFilterPillsEstimate = 56.0;

  /// The bar's course slots, its Courses item and the empty hub's height all
  /// depend on whether adding a course is hidden for a managed student, which
  /// a `/mine` read can change without any room update. This rebuild is what
  /// redraws them.
  void _onProtectedStatus() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    ProtectedCourseStatusStore.instance.addListener(_onProtectedStatus);
    // The activity plan's minimized rest (its opening stop — there is no
    // taller mid-level: its only extra over minimized was a sliver of the
    // media, not worth a stop) fits the CTA area the start page measures
    // ([ActivitySheetCtaHeight.minimizedSheetHeight]), so rebuild when it
    // changes. It reuses the cavity's half stop, so nothing sits between it
    // and full, and collapsed stays the drag-down dismissal. It stays below
    // `kActivityCompactMaxHeight` in activity_sessions_start_view.dart, which
    // tells the body to drop its content. See
    // activity-start-page.instructions.md, "The sheet and its container".
    ActivitySheetCtaHeight.notifier.addListener(_onCtaHeightChanged);
  }

  @override
  void dispose() {
    ProtectedCourseStatusStore.instance.removeListener(_onProtectedStatus);
    ActivitySheetCtaHeight.notifier.removeListener(_onCtaHeightChanged);
    super.dispose();
  }

  /// The start page reports its CTA height after its frame and resets it when
  /// it is disposed, which happens while the tree is locked; rebuilding on the
  /// next frame is safe from both.
  void _onCtaHeightChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The course PREVIEW's minimized rest height (#7826): the cavity handle +
  /// the header tile + the CTA row, description/modules dropped. Only the
  /// tapped course rests low — the lists stay full. Kept in step with
  /// `kCoursePreviewCompactMaxHeight` in selected_course_view.dart. The
  /// create-course preview rests taller by its settings rows.
  static const double _coursePreviewSheetMinimizedHeight = 188.0;

  static double _coursePreviewRestHeight(Object? param) =>
      _coursePreviewSheetMinimizedHeight +
      (param is AddCoursePageTokenParam && param.isCreateCoursePreview
          ? CourseCreationSettings.heightAllowance
          : 0.0);

  GoRouterState get state => widget.state;
  _ShellLayout get layout => widget.layout;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final client = Matrix.of(context).client;
    final uri = state.uri;
    final screenHeight = MediaQuery.sizeOf(context).height;

    final activeSpaceId = activeSpaceIdFor(uri);

    // The cavity: the focused section surface hosted bare (the widget is the
    // card; the surface brings its own header/close). A course keys its height
    // memory by the space id (#7332), an activity by its own id; the sections
    // key by name so their memory is their own.
    final cavityToken = layout.cavityIndex == null
        ? null
        : layout.leftTokens[layout.cavityIndex!];
    final isCourseCavity = cavityToken?.type.isCoursePanel == true;
    final isActivityCavity = cavityToken?.type == PanelTypesEnum.activity;
    // The add-course flow's single-course PREVIEW state (#7826): rests low
    // over the scoped map, unlike the flow's full-height list/form steps.
    final cavityParam = cavityToken?.param;
    final isCoursePreviewCavity =
        cavityToken?.type == PanelTypesEnum.addcoursepage &&
        cavityParam is AddCoursePageTokenParam &&
        cavityParam.isCoursePreview;
    // The own-flow's post-create INVITE step: deterministic full open (own
    // key, no height memory) so a dragged list/preview height can't carry
    // onto it.
    final isCourseInviteCavity =
        cavityToken?.type == PanelTypesEnum.addcoursepage &&
        cavityParam is AddCoursePageTokenParam &&
        cavityParam.showNewCourseInvitePage;
    final cavitySection = cavityToken?.type.cavitySection;

    // The floating search bar (routing.instructions.md → Single-column search
    // bar), riding the widget's topAttachment slot. It drives the map's own
    // filter (reached through the persistent map's State) in BOTH scopes — a
    // course scope narrows which activities compete, not whether the learner
    // can search within them (#7716). There is no narrow results list — the
    // pins ARE the results. The verdict-driven empty-view card and the
    // collapsible filter surface mount ABOVE the bar, since the bar sits at the
    // bottom on narrow layouts.
    final mapController =
        _persistentWorldMapKey.currentState as WorldMapController?;
    // Not over a selected activity or an open section sheet: the bar only rides
    // the exposed map band, which those cover (#7640). Over a COURSE-scoped map
    // the slot belongs to the course context bar instead (#8736, reversing
    // #7716 and the compact-icon minimize it rested at) — the scoped map has to
    // say which course scopes it, on narrow as on web.
    final showsSearchBar = cavityToken == null && activeSpaceId == null;
    final searchBar = showsSearchBar && mapController != null
        ? MobileSearchBar(
            hintText: l10n.mapSearchHint,
            query: mapController.filter.query,
            onQueryChanged: mapController.setQuery,
            // The verdict-driven empty-view card (the web overlay's twin):
            // when the view shows no matches, the controller diagnoses WHY
            // (off-screen matches / pill-excluded matches / a dead query) and
            // the card offers the matching remedy. Builders read the map live
            // on each bar rebuild; the viewRevision tick triggers those
            // rebuilds for changes that don't originate in the bar (a pill
            // tap, a pin load after zooming out).
            emptyVerdict: () => mapController.emptyVerdict,
            canZoomOut: () => mapController.canZoomOut,
            // Drives the level-fallback notice: when the chosen Level pill has
            // no content, the map matches the nearest level that does and says
            // so here (world-map.instructions.md, "Empty levels fall back to
            // the nearest one with content").
            filter: () => mapController.filter,
            onWidenSearch: mapController.widenFilters,
            // All the way out, to the view that shows the most matching pins
            // in the map nothing covers (#8121, #10372), so one tap reveals
            // the most matches a floor-zoomed narrow viewport can show.
            onZoomOut: mapController.revealMatches,
            viewRevision: mapController.viewRevision,
            // The collapsible filter surface riding above the bar — the narrow
            // twin of the wide overlay's [WorldMapFilterBar], wired to the same
            // controller callbacks. Reads the filter live (the shell is not
            // rebuilt by the map's setState) and collapses on a map pan.
            filtersChild: WorldMapMobileFilters(
              filterBuilder: () => mapController.filter,
              onSetLevel: mapController.setCefrLevel,
              onSetPartySize: mapController.setPartySize,
              onSetStatus: mapController.setStatus,
              onReset: mapController.resetFilters,
              collapseSignal: mapController.mapPanTick,
              filterRevision: mapController.viewRevision,
            ),
          )
        : null;

    // Narrow carries NO course context bar. Under `?c=` the course panel is
    // always mounted at least at its peek, and that peek IS this same header
    // in this same slot — a bar here would be a verbatim duplicate of the
    // panel it points at (#8816, narrowing #8736 to wide; see
    // world-map.instructions.md -> The course context bar).
    //
    // What a course-scoped map does carry here is the empty-view card
    // ([showsCourseMapNotice]), while the course sheet rests at its peek.
    final showsNotice = showsCourseMapNotice(
      cavityToken: cavityToken,
      activeSpaceId: activeSpaceId,
    );
    final courseMapNotice = showsNotice && mapController != null
        ? MobileCourseMapNotice(
            emptyVerdict: () => mapController.emptyVerdict,
            canZoomOut: () => mapController.canZoomOut,
            onWidenSearch: mapController.widenFilters,
            onRevealMatches: mapController.revealMatches,
            viewRevision: mapController.viewRevision,
          )
        : null;
    final topAttachment = searchBar ?? courseMapNotice;

    // Full height: the widget grows until whatever rides above it sits
    // immediately below the analytics bar (routing.instructions.md).
    // [MobileNavWidget.maxHeightFraction] caps the CAVITY only — the rail row
    // and any search bar stack around it inside the same box — so the
    // reservation must count everything else in the vertical chain explicitly:
    // top safe area + analytics bar (margin + real height) + the search-bar
    // allowance ONLY when a search bar actually rides the widget + rail row +
    // bottom margin + bottom safe area + one margin of breathing room below
    // the bar. Omitting the rail row here previously let a fully-expanded
    // widget push the search bar under the analytics bar.
    final reserved = _ShellLayout.navChromeReserved(
      screenPadding: widget.screenPadding,
      // The course map's notice is not reserved for: it draws only while
      // the sheet rests at its peek, never beside a full-height one.
      hasSearchBar: searchBar != null,
      // The activity plan has no rail and covers the analytics bar at full, so
      // its full-height bound extends through both bands. The course preview
      // hides the rail too (#7826) but keeps the analytics bar.
      reserveAnalyticsBar: !isActivityCavity,
      reserveRail: !isActivityCavity && !isCoursePreviewCavity,
    );
    final maxHeightFraction = screenHeight <= 0
        ? 0.8
        : ((screenHeight - reserved) / screenHeight).clamp(0.3, 0.95);

    // The chats sheet opens showing ALL its chats when they fit: header +
    // one row per visible chat, capped by maxHeightFraction (the height below
    // the analytics bar). Row height is an estimate (a two-line ChatListItem);
    // a slight overshoot only adds breathing room, and the cap absorbs long
    // lists. Uses the same visibility predicate as the list's all-chats
    // filter so the estimate counts what actually renders — the chat rooms
    // plus the bot / support tiles, which take a row each without being rooms,
    // and the invite-a-friend prompt while the list carries it (#8395), so
    // its button shows rather than waiting behind a drag.
    double? preferredCavityHeight;
    if (isActivityCavity) {
      preferredCavityHeight = ActivitySheetCtaHeight.minimizedSheetHeight(
        ActivitySheetCtaHeight.notifier.value,
      );
    } else if (isCoursePreviewCavity) {
      preferredCavityHeight = _coursePreviewRestHeight(cavityParam);
    } else if (cavityToken?.type == PanelTypesEnum.chats) {
      final visibleChats = client.rooms
          .where((room) => !room.isHiddenRoom && !room.isSpace)
          .length;
      final visibleRows = visibleChats + DMListTile.tileCount(client);
      preferredCavityHeight =
          _chatsSheetHeaderAllowance +
          visibleRows * _chatsSheetRowEstimate +
          (client.hasFriendDM ? 0 : FriendDMPrompt.estimatedHeight);
    } else if (cavityToken?.type == PanelTypesEnum.addcourse &&
        cavityToken?.param is! AddCoursePageTokenParam) {
      // The Courses hub opens tall enough to show all joined courses (or the
      // add-course buttons when there are none), capped by maxHeightFraction —
      // no longer defaulting to half (#7692). Same joined-course predicate as
      // the hub list, so the estimate counts exactly what renders.
      //
      // Content-fit is the HUB's rule only. Its subpages (browse public
      // courses, start my own, enter a code) show unrelated content that
      // arrives asynchronously, so a height derived from the joined-course
      // count leaves their lists too short to build a single row — browse then
      // reads as "no courses" until the learner drags the sheet up (#7542).
      // They open at FULL height instead (`defaultCavityToFull`, #8659): their
      // content has nothing to do with the map behind them, so the sheet leads.
      final courses = client.sortedCourses(l10n);
      preferredCavityHeight =
          _chatsSheetHeaderAllowance +
          (courses.isEmpty
              ? (AddCourseHiddenBuilder.hiddenFor(client.userID)
                    ? 0
                    : _coursesSheetAddOptionsAllowance)
              : courses.length * _coursesSheetRowEstimate +
                    (LeftPanelCoursesListView.showsSearchBar(courses)
                        ? _coursesSheetSearchBarEstimate
                        : 0) +
                    (CourseRoleFilter.appliesTo(courses)
                        ? _coursesSheetFilterPillsEstimate
                        : 0));
    }

    String? cavityKey;
    if (cavityToken != null) {
      final param = cavityToken.param;
      if (isCourseCavity) {
        cavityKey = activeSpaceId ?? cavityToken.type.name;
      } else if (isActivityCavity) {
        cavityKey = param is ActivityTokenParam
            ? param.activityId
            : cavityToken.type.name;
      } else if (isCoursePreviewCavity) {
        // Distinct keys per step, so push/pop re-derive their own defaults
        // instead of restoring each other's heights (#7826).
        cavityKey = '${cavityToken.type.name}:preview';
      } else if (isCourseInviteCavity) {
        cavityKey = '${cavityToken.type.name}:invite';
      } else {
        cavityKey = cavityToken.type.name;
      }
    }

    // The hosted panel is built once per layer build, OUTSIDE the sync-driven
    // StreamBuilder below, so a shortcut refresh hands MobileNavWidget the
    // identical child instance and the cavity subtree is skipped, not rebuilt.
    final Widget? cavityChild = cavityToken == null
        ? null
        : FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: WorkspaceLeftPanel(
              token: cavityToken,
              currentUri: uri,
              bare: true,
              shareItems: state.navigatorShareItems(cavityToken),
              courseCreationCompleter: state.navigatorCourseCompleter(
                cavityToken,
              ),
            ),
          );

    // Positioned.fill, NOT a bottom-anchored strip: the widget bottom-aligns
    // its own box, and its tap-outside barrier must span the whole screen so a
    // map tap collapses the cavity (live QA — a bottom-anchored mount clipped
    // the barrier to the widget's own bounds).
    //
    // The course-shortcut slot resolves against the live joined-course set, so
    // it has to react to sync: without this, a course deleted while the layer
    // is up stays in the slot until the next route-driven rebuild (#8599). The
    // web rail rebuilds on every rate-limited room update
    // (navigation_rail.dart); here the stream is further reduced to the slot's
    // own fingerprint and distinct(), so the nav widget rebuilds only when the
    // slot would actually render differently.
    return Positioned.fill(
      child: StreamBuilder(
        stream: client.onSync.stream
            .where((s) => s.hasRoomUpdate)
            .rateLimit(const Duration(seconds: 1))
            .map(
              (_) => courseBarFingerprint(
                client,
                l10n,
                activeSpaceId: activeSpaceId,
              ),
            )
            .distinct(),
        builder: (context, _) {
          // Resolved inside the builder so every emission — and every layer
          // rebuild — reads the current joined-course set. All five
          // shortcut-derived inputs (icon, label, selected, tap target,
          // hostsCavity) come from this one resolution, which is what makes
          // MobileNavWidget the smallest unit the stream can consistently wrap.
          // With no course and adding one turned off for a managed student,
          // the slot is not drawn: the app hides what a student may not use
          // rather than showing it locked (managed-accounts.instructions.md).
          final addHidden = AddCourseHiddenBuilder.hiddenFor(client.userID);
          // That student with fewer than 3 courses has no Courses item: with
          // two, each course takes a slot, in the Courses list's order. The
          // shortcut is resolved here, once, per the comment above.
          final shortcutCourse = courseBarShortcutCourse(
            client,
            l10n,
            activeSpaceId: activeSpaceId,
          );
          final second = courseBarSecondCourse(client, l10n);
          return MobileNavWidget(
            // Kept while a course invitation waits: on a phone the Courses
            // list is the only place an invited course shows.
            showCoursesItem: !client.hidesCoursesList,
            secondCourseSlot: second == null
                ? null
                : MobileCourseSlot(
                    icon: _CourseSlotAvatar(course: second),
                    label: second.getLocalizedDisplayname(MatrixLocals(l10n)),
                    selected:
                        second.id == activeSpaceId && !coursesHubIsOpen(uri),
                    hostsCavity: courseShortcutHostsCavity(
                      cavityToken: cavityToken,
                      shortcutCourseId: second.id,
                      activeSpaceId: activeSpaceId,
                    ),
                    onTap: () => context.go(
                      WorkspaceNav.openCourseSection(
                        uri,
                        second.id,
                        keepRoom: false,
                        clearRight: true,
                      ),
                    ),
                  ),
            activeSection: sectionFor(uri),
            courseShortcutIcon: shortcutCourse != null
                ? _CourseSlotAvatar(course: shortcutCourse)
                : const Icon(Icons.add),
            courseShortcutLabel: shortcutCourse != null
                ? shortcutCourse.getLocalizedDisplayname(MatrixLocals(l10n))
                : l10n.addCourse,
            showCourseShortcut: shortcutCourse != null || !addHidden,
            // Not while the Courses hub is open: the hub keeps the `?c=` context
            // it was opened over, and the Courses item — not the shortcut — is
            // what should light for it (#8605; mirrors the web rail).
            courseShortcutSelected:
                shortcutCourse != null &&
                shortcutCourse.id == activeSpaceId &&
                !coursesHubIsOpen(uri),
            // Rail navigations clear the right list: on one column a section and
            // a right panel are peers in the same slot, so opening a section must
            // close an open analytics/settings panel instead of leaving it stale
            // behind the sheet (routing.instructions.md → Single-column bottom
            // nav; the mirror of the analytics bar's closeSections).
            onCourseShortcutTap: () => context.go(
              shortcutCourse != null
                  // No section param even for a knock-badged course: knocks
                  // surface in the Catch up card at the top of the page (#8357),
                  // which a scroll-to-Chats would skip right past.
                  ? WorkspaceNav.openCourseSection(
                      uri,
                      shortcutCourse.id,
                      keepRoom: false,
                      clearRight: true,
                    )
                  : WorkspaceNav.setSection(
                      uri,
                      const AddCoursePanelToken(),
                      keepRoom: false,
                      clearRight: true,
                    ),
            ),
            // The same unread badge the web rail's Chats item wears
            // (navigation_rail.dart): every unread chat, in a course or not,
            // on the same sync-driven rebuild — so the two tabs can't disagree
            // (#8129).
            chatsBadgeBuilder: (child) => StreamBuilder(
              stream: client.onSync.stream
                  .where((s) => s.hasRoomUpdate)
                  .rateLimit(const Duration(seconds: 1)),
              builder: (context, _) => UnreadRoomsBadge(
                rooms: client.unreadRooms,
                // Sits at the icon's corner with the web rail's proportions: the
                // rail badge covers ~30% of its 41px icon, so over this 24px icon
                // the badge must ride further up-and-out — at (4,4) it covered
                // half the glyph and read as touching it. The badge Stack is
                // Clip.none and the rail row leaves 8px above the 48px button, so
                // the small negative overhang stays fully visible.
                badgePosition: BadgePosition.topEnd(top: -1, end: -1),
                child: child,
              ),
            ),
            // The number of every course the bar gives no slot of its own,
            // an invited course included: what waits there is otherwise
            // invisible until the learner opens the Courses hub (#8190). Same
            // list as the hub, so the badge has a course behind it there.
            coursesBadgeBuilder: (child) => StreamBuilder(
              stream: client.onSync.stream
                  .where((s) => s.hasRoomUpdate)
                  .rateLimit(const Duration(seconds: 1)),
              builder: (context, _) => CourseNumberBuilder(
                client: client,
                courses: coursesWithoutBarSlot(
                  client,
                  l10n,
                  activeSpaceId: activeSpaceId,
                ),
                builder: (context, number) => CourseNumberBadge(
                  number: number,
                  // The unread badge's position on the sibling Chats tab —
                  // both ride the corner of a 24px rail icon.
                  position: BadgePosition.topEnd(top: -1, end: -1),
                  child: child,
                ),
              ),
            ),
            onSectionTap: (section) => context.go(switch (section) {
              // World is home: clear every panel and reveal the full map.
              AppSection.world => WorkspaceNav.clearAll(),
              AppSection.chats => WorkspaceNav.setSection(
                uri,
                const ChatsPanelToken(),
                keepRoom: false,
                clearRight: true,
              ),
              AppSection.courses => WorkspaceNav.setSection(
                uri,
                const AddCoursePanelToken(),
                keepRoom: false,
                clearRight: true,
              ),
            }),
            cavitySection: cavitySection,
            // The shortcut hosts the cavity when it is showing that surface: the
            // shortcut's own course sheet, or — with no courses joined, where the
            // slot is the `+` button — the add-course hub (#8098).
            courseShortcutHostsCavity: courseShortcutHostsCavity(
              cavityToken: cavityToken,
              shortcutCourseId: shortcutCourse?.id,
              activeSpaceId: activeSpaceId,
            ),
            cavityChild: cavityChild,
            cavityKey: cavityKey,
            // The course scope (`?c=`): a course's height is remembered while this
            // holds its id and forgotten when it leaves (World / a different
            // course). Opening a chat or activity from the course keeps it, so the
            // course reopens where it was left (#7332).
            cavityContextId: activeSpaceId,
            // A course card opens at peek (the map leads); the add-course
            // subpages open at full (their content is unrelated to the map,
            // #8659) — except the single-course preview they push, which
            // rests low (#7826); other sections and the activity plan open at
            // the half stop (for the plan that stop is its minimized rest, so
            // its pin stays visible above — the Google Maps UX).
            cavityDefaultsToPeek: cavityToken?.type.defaultCavityToPeek == true,
            cavityDefaultsToFull:
                cavityToken?.type.defaultCavityToFull == true &&
                !isCoursePreviewCavity,
            // Dismissing the activity plan sheet (drag down, or its own back/X)
            // CLOSES the plan — dropping its token clears the map's activity
            // focus (#7614; world-map.instructions.md). Map taps do NOT dismiss:
            // the map stays live around the sheet (mapStaysLive below), so a tap
            // on another pin moves the selection directly. Sections and the
            // course card keep collapse-not-close. Dragging a course PREVIEW
            // down pops back to its list (#7826).
            onDismissed: cavityToken != null && isActivityCavity
                ? () => context.go(WorkspaceNav.closeLeft(uri, cavityToken))
                : isCoursePreviewCavity
                ? () => context.go(
                    WorkspaceNav.openAddCoursePage(uri, cavityParam.subpage),
                  )
                : null,
            // The map stays interactive around the activity plan, course card,
            // and course-preview sheets: taps/pans in the exposed map pass
            // through — tap another pin to select it directly; panning never
            // dismisses. Dismissal is the drag-down handle or the sheet's own
            // close control (#7742).
            mapStaysLive:
                isActivityCavity || isCourseCavity || isCoursePreviewCavity,
            // Tapping the plan's (or the course preview's) minimized rest
            // expands it to full, alongside dragging up.
            tapBodyExpands: isActivityCavity || isCoursePreviewCavity,
            // The activity plan covers the nav rail and owns the container; its
            // app-bar X/back is the way out (which restores the rail). The
            // course preview does the same (#7826).
            hideRail: isActivityCavity || isCoursePreviewCavity,
            // Publish whether the activity plan is at full — the shell hides the
            // analytics bar under it. Any other cavity reports false, so
            // switching away resets it.
            onCavityFullChanged: (full) =>
                ActivitySheetFull.set(value: isActivityCavity && full),
            maxHeightFraction: maxHeightFraction,
            preferredCavityHeightPx: preferredCavityHeight,
            // The activity plan's open stop is deterministic: it never remembers a
            // manual resize, so a maximized activity reopens minimized rather than
            // carrying its height over (activity-start-page.instructions.md). The
            // course preview and the post-create invite step follow the same
            // rule (#7826). Other cavities keep their remembered height.
            rememberHeight:
                !isActivityCavity &&
                !isCoursePreviewCavity &&
                !isCourseInviteCavity,
            topAttachment: topAttachment,
            topAttachmentWhileCollapsedOnly: searchBar == null,
            keyboardInset: widget.keyboardInset,
          );
        },
      ),
    );
  }
}

/// Whether [token] is the add-course flow's single-course PREVIEW state
/// (#7826) — shared by the narrow cavity config, the camera's bottom padding,
/// and the map-context derivation so the three can't disagree.
bool _tokenIsCoursePreview(PanelToken token) {
  final param = token.param;
  return token.type == PanelTypesEnum.addcoursepage &&
      param is AddCoursePageTokenParam &&
      param.isCoursePreview;
}

/// The scope the map should PREVIEW, or null when no course preview is open
/// (#7826) — own: the plan from the token; browse: the room and its plan via
/// [CoursePreviewPlans] once the room summary lands (null until then). Built
/// the way [CoursePreviewPlans.publish] builds it, so the two are equal.
CoursePreviewMapContext? _previewMapContextFor(List<PanelToken> leftTokens) {
  for (final token in leftTokens) {
    if (!_tokenIsCoursePreview(token)) continue;
    final param = token.param;
    if (param is! AddCoursePageTokenParam) continue;
    switch (param.subpage) {
      case AddCourseSubpageEnum.own:
        final planId = param.createCourseId;
        return planId == null ? null : CoursePreviewMapContext(planId);
      case AddCourseSubpageEnum.browse:
        final roomId = param.previewRoomId;
        if (roomId == null) return null;
        final previewRoomId = shortRoomId(roomId);
        final planId = CoursePreviewPlans.planIdFor(previewRoomId);
        return planId == null
            ? null
            : CoursePreviewMapContext(planId, roomId: previewRoomId);
      case AddCourseSubpageEnum.private:
        return null;
    }
  }
  return null;
}

/// Device-local memory of the last course the learner opened, for the narrow
/// rail's course-shortcut slot. Ephemeral view state, deliberately outside the
/// URL (routing.instructions.md → Single-column bottom nav). Module-level so it
/// survives shell rebuilds; resets with the process.
String? _lastCourseShortcutId;

@visibleForTesting
void resetCourseShortcutMemoryForTest() => _lastCourseShortcutId = null;

/// Resolves the narrow rail's course-shortcut slot against the CURRENT
/// joined-course set (routing.instructions.md → Single-column bottom nav):
/// null (the `+` add-course button) when no courses are joined, the single
/// course when exactly one, the most-recently-opened course otherwise. When
/// the remembered course is no longer joined — deleted, or left — the slot
/// falls back to the first joined space (#8599; the SDK orders rooms by
/// recency, so that is the most recently active course).
///
/// Also records [activeSpaceId] as the most-recent course while it is joined:
/// calling this is what keeps the memory current, so every caller shares one
/// definition of "most recent".
Room? resolveCourseShortcut(Client client, {required String? activeSpaceId}) {
  final joined = client.rooms
      .where((r) => r.isSpace && r.membership == Membership.join)
      .toList();
  if (activeSpaceId != null &&
      joined.any((space) => space.id == activeSpaceId)) {
    _lastCourseShortcutId = activeSpaceId;
  }
  return joined.isEmpty
      ? null
      : joined.length == 1
      ? joined.first
      : joined.firstWhere(
          (space) => space.id == _lastCourseShortcutId,
          orElse: () => joined.first,
        );
}

/// What the shortcut slot renders, reduced to one comparable string — the
/// course's identity, avatar, and name ('' for the `+` button) — so the
/// sync-driven rebuild in [_MobileNavLayerState] fires only when the slot
/// would actually change (#8599), not on every room update.
String courseShortcutFingerprint(Room? course) => course == null
    ? ''
    : '${course.id}|${course.avatar}|${course.getLocalizedDisplayname()}';

/// The courses drawn in their own phone-bar slots: a managed student with the
/// Courses list hidden and two courses gets both, in the list's order. Empty
/// otherwise. Checks the managed status first, so other users never sort
/// their courses here.
List<Room> _coursesInOwnBarSlots(Client client, L10n l10n) {
  if (!client.hidesCoursesList) return const [];
  final joined = client.joinedCoursesInListOrder(l10n);
  return joined.length > 1 ? joined : const [];
}

/// The course in the phone bar's shortcut slot: the first of a managed
/// student's two courses, so the bar keeps the Courses list's order and the
/// tour's Courses step opens the course it points at; otherwise
/// [resolveCourseShortcut].
Room? courseBarShortcutCourse(
  Client client,
  L10n l10n, {
  required String? activeSpaceId,
}) =>
    _coursesInOwnBarSlots(client, l10n).firstOrNull ??
    resolveCourseShortcut(client, activeSpaceId: activeSpaceId);

/// The course in the phone bar's second slot, after the shortcut, or null
/// when there is none.
Room? courseBarSecondCourse(Client client, L10n l10n) =>
    _coursesInOwnBarSlots(client, l10n).elementAtOrNull(1);

/// The courses of the Courses list that the phone bar gives no slot of its
/// own: the Courses item carries their numbers.
List<Room> coursesWithoutBarSlot(
  Client client,
  L10n l10n, {
  required String? activeSpaceId,
}) {
  final inSlots = {
    courseBarShortcutCourse(client, l10n, activeSpaceId: activeSpaceId)?.id,
    courseBarSecondCourse(client, l10n)?.id,
  };
  return client
      .sortedCourses(l10n)
      .where((course) => !inSlots.contains(course.id))
      .toList();
}

/// What the bar's course slots render, as one comparable string: the shortcut,
/// the second course, and whether an invitation waits, which keeps the
/// Courses item. The sync-driven rebuild in [_MobileNavLayerState] fires when
/// this changes; a change of managed status rebuilds through its own listener.
String courseBarFingerprint(
  Client client,
  L10n l10n, {
  required String? activeSpaceId,
}) => [
  courseShortcutFingerprint(
    courseBarShortcutCourse(client, l10n, activeSpaceId: activeSpaceId),
  ),
  courseShortcutFingerprint(courseBarSecondCourse(client, l10n)),
  if (client.hasCourseInvite) 'invited',
].join('#');

/// A course's avatar in a phone-bar slot, with the course's number the web
/// rail's course avatar wears.
class _CourseSlotAvatar extends StatelessWidget {
  final Room course;

  const _CourseSlotAvatar({required this.course});

  @override
  Widget build(BuildContext context) => CourseNumberBuilder.single(
    course: course,
    builder: (context, number) => CourseAvatar(
      avatar: course.avatar,
      courseId: course.coursePlan?.uuid,
      displayname: course.getLocalizedDisplayname(
        MatrixLocals(L10n.of(context)),
      ),
      size: 32,
      number: number,
    ),
  );
}

/// Every layout fact the [WorkspaceShell] derives from the current route +
/// viewport, resolved once per build into one immutable bundle so `build` reads
/// each value by name instead of threading a wall of interdependent locals.
///
/// [resolve] is the single home for that derivation (moved verbatim from the old
/// inline `build`), including the build-time [_paneRecency] sync that picks the
/// narrow focus. [scheduleControllers] applies the per-frame side-effects that
/// must run AFTER the frame (publishing map context / panel focus / pin state to
/// their controllers). See `routing.instructions.md`.
@immutable
class _ShellLayout {
  /// One shared margin for every floating chrome edge (the rail pill and the
  /// top-right cluster), so they inset from the viewport identically.
  static const double chromeMargin = 12.0;

  /// The column-mode rail's width inside its dock's border.
  static const double railWidth = FluffyThemes.navRailWidth + 1.0;

  /// Height reserved for the narrow analytics bar when placing content below
  /// it: the bar's top margin ([chromeMargin]) plus its real rendered height
  /// ([WorldAnalyticsBar.expandedHeight]). Derived, not guessed — an earlier
  /// hand-picked 64 under-measured the 90px bar, so right panels' close
  /// controls rendered under the avatar column.
  static const double analyticsBarAllowance =
      chromeMargin + WorldAnalyticsBar.expandedHeight;

  /// Height reserved for the floating search bar riding above the nav widget —
  /// the widget's full-height bound stops the SEARCH BAR just below the
  /// analytics bar (routing.instructions.md → Single-column search bar).
  static const double searchBarAllowance = 56.0;

  /// The vertical chain around the nav widget's CAVITY that its full-height
  /// bound must reserve: top safe area + analytics bar + the search-bar
  /// allowance when one rides the widget + the rail row + bottom margin +
  /// bottom safe area + one margin of breathing room below the bar. Shared by
  /// the nav layer's [MobileNavWidget.maxHeightFraction] and the map's
  /// bottom camera padding ([mapBottomOverlay]) so the two can't drift.
  static double navChromeReserved({
    required EdgeInsets screenPadding,
    required bool hasSearchBar,
    // Set false to leave a band out of the reservation, letting the cavity's
    // full height extend through it: the activity plan has no rail and covers
    // the analytics bar at full.
    bool reserveAnalyticsBar = true,
    bool reserveRail = true,
  }) =>
      screenPadding.top +
      (reserveAnalyticsBar ? analyticsBarAllowance : 0.0) +
      (hasSearchBar ? searchBarAllowance : 0.0) +
      (reserveRail ? MobileNavWidget.railRowHeight : 0.0) +
      screenPadding.bottom +
      chromeMargin * 2;

  /// Whether the nav rail shows (vertical-left in column mode, bottom bar narrow).
  final bool navRail;

  /// Left-/right-column panel tokens from the URL — the single source of truth
  /// for what's open. Parallel to [layout].left / [layout].right.
  final List<PanelToken> leftTokens;
  final List<PanelToken> rightTokens;

  /// The resolved panel placement (slots, cluster visibility, map camera
  /// padding) from [PanelAllocator].
  final WorkspaceLayout allocation;

  /// The route [sideView]. The activity plan is no
  /// longer rendered here — it is a left panel hosted by [WorkspaceLeftPanel].
  final Widget canvasChild;

  /// Index into [leftTokens] of the panel hosted in the nav widget's expandable
  /// **cavity** on a narrow screen — the chat list, the Courses/add-course hub,
  /// the course family (card + coursepage detail), or the activity plan (a
  /// sheet resting minimized, with the camera on its pin — the Google Maps UX).
  /// Null
  /// when nothing cavity-hosted is the narrow focus; [hasCavity] is its
  /// presence. Full-screen surfaces (a room, a session, any right panel) never
  /// ride the cavity. See `routing.instructions.md` → Single-column bottom nav.
  final int? cavityIndex;
  final bool hasCavity;

  /// The floating nav widget (rail + cavity) shows whenever the narrow chrome
  /// does, EXCEPT under a focused full-screen surface — which covers it. This
  /// replaces the old "bottom nav only at a section root" rule: the rail is now
  /// present (collapsed at minimum) wherever the map or a cavity is the ground.
  final bool navWidgetVisible;

  /// Whether the narrow analytics NAV BAR mounts (always in full form): over
  /// the map, a cavity, and an open right panel (the bar heads the panel).
  /// Absent on full-screen chats (the chat's app bar hosts
  /// [AnalyticsHeaderAvatar] instead) and on route-driven detail pages
  /// (nothing — they carry their own navigation). See
  /// `routing.instructions.md` → Single-column analytics nav bar.
  final bool analyticsBarVisible;

  /// A narrow full-screen LEFT surface — a live room / session, the DM
  /// picker — is FULL-BLEED: it keeps the safe-area frame every panel has,
  /// and the shell paints the status-bar and home-indicator bands around it
  /// in the surface's own colours ([_FullBleedBackdrop]), so no map shows
  /// above its header or below its composer (#7554, #8879). Every other
  /// narrow ground (the map, a cavity, a right panel under the analytics
  /// bar) leaves the map visible there. See `routing.instructions.md` →
  /// Single-column (narrow and mobile) mode.
  final bool fullBleedFocus;

  /// Whether this layout resolved in two-column mode (chrome picks the web rail
  /// + cluster) or narrow mode (the mobile nav widget + analytics bar).
  final bool isColumnMode;

  /// Where the left column ends — the center detail and the map's left camera
  /// padding both begin here so neither slides under a left panel.
  final double leftInset;

  /// Map camera left padding (the left inset plus any center detail width).
  final double mapLeftOverlay;

  /// The part of [mapLeftOverlay] the map's cards and mid pins keep clear of
  /// ([mapPinLeftOverlayFor]).
  final double mapPinLeftOverlay;

  /// The course context bar's footprint over the full-bleed map, while the
  /// course panel rests at its floor; null otherwise. The collapsed panel is
  /// not seated, so it is not part of [mapLeftOverlay] — only this band is
  /// covered (#9291).
  final Rect? mapCourseBarRect;

  /// Map camera bottom padding: the vertical band the narrow activity-plan
  /// sheet occupies at its half-rest state, so a focused pin centers in the
  /// exposed map above the sheet (#7640). 0 everywhere else.
  final double mapBottomOverlay;

  /// The collapsed course panel is seated at the head of [leftTokens] — draw
  /// that slot as the context bar rather than the card (#9037).
  final bool courseAtFloor;

  /// The course card is appearing where the context bar was on the previous
  /// build, so it grows out of the bar ([CourseCardReveal], #8866).
  final bool revealCoursePanel;

  /// The map actually visible between the open side panels (viewport − left
  /// overlay − right overlay) — drives the pin-density budget
  /// ([budgetForWidth] in world_map_pin_budget.dart).
  final double availableVisibleMapWidth;

  // Side-effect inputs, published post-frame by [scheduleControllers].
  final MapContext mapContext;
  final String? focusedLeftToken;
  final bool mapCoveredByPanel;

  const _ShellLayout({
    required this.navRail,
    required this.leftTokens,
    required this.rightTokens,
    required this.allocation,
    required this.canvasChild,
    required this.cavityIndex,
    required this.hasCavity,
    required this.navWidgetVisible,
    required this.analyticsBarVisible,
    required this.fullBleedFocus,
    required this.isColumnMode,
    required this.leftInset,
    required this.mapLeftOverlay,
    required this.mapPinLeftOverlay,
    required this.mapCourseBarRect,
    required this.mapBottomOverlay,
    required this.courseAtFloor,
    required this.revealCoursePanel,
    required this.availableVisibleMapWidth,
    required this.mapContext,
    required this.focusedLeftToken,
    required this.mapCoveredByPanel,
  });

  factory _ShellLayout.resolve(
    BuildContext context, {
    required GoRouterState state,
    required Widget sideView,
  }) {
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final navRail = showNavRail(state, isColumnMode);

    // Left-column panels named by the URL's `?left=` list — the same token
    // model as the right column. Every section is token-driven now (the
    // route-driven `_MainView` left card was retired), so the left column is
    // entirely the allocator's; the only fixed left inset is the nav rail.
    final parsedLeft = parseOpenPanels(state.uri).left;

    // A `?c=` context with no `course` token is the course panel COLLAPSED
    // (routing.instructions.md → Closing a panel: X or back arrow), and its collapsed
    // state — the context bar — is a panel like any other, seated here rather
    // than drawn as chrome somewhere else (#9037).
    //
    // But only when the column is otherwise EMPTY. A one-line bar is not worth
    // a panel's vertical strip of the workspace, so with anything else open the
    // collapsed course simply is not seated: the panel beside it keeps the rail
    // and widens into the freed strip. That is why every producer seats the
    // course LAST — collapsing then hands its width back without moving what is
    // open beside it, and expanding takes it back from the same end.
    //
    // Wide only: on narrow the nav cavity's peek is the course's floor and the
    // cavity is always its host (#8816).
    final courseAtFloor =
        isColumnMode &&
        activeSpaceIdFor(state.uri) != null &&
        parsedLeft.isEmpty;
    final leftTokens = courseAtFloor ? const [CoursePanelToken()] : parsedLeft;
    final leftDefs = [for (final token in leftTokens) token.type.def];
    final hasLeftTokens = leftTokens.isNotEmpty;

    // The single live left chat panel, if any — the focus signal a chat's
    // ChatController listens to instead of the router. By the one-live-view rule
    // a `room` and a `session` are mutually exclusive, so the first room-or-session
    // token is the live one; publish it (a `session` review is a real timeline
    // too, so it must be focusable exactly like a `room`). ChatController matches
    // by bare room id, so either token type focuses correctly. Published
    // post-frame in [scheduleControllers].
    String? focusedLeftToken;
    for (final token in leftTokens) {
      if (token.type.isRoomPanel) {
        focusedLeftToken = token.encode();
        break;
      }
    }

    // world_v2: the rail is vertical-left in column mode and a bottom bar in
    // narrow mode, so it only offsets the canvas in column mode. The left inset
    // is just the rail now — there is no route-driven left card to reserve for.
    final columnWidth = isColumnMode && navRail
        ? WorkspaceShell.railGutter
        : 0.0;

    final activeSpaceId = activeSpaceIdFor(state.uri);

    final viewport = MediaQuery.sizeOf(context).width;

    // Right-column panels from the URL — the single source of truth for what's
    // open. Every token parsed here has a valid right-column def (the parser
    // dropped unknown/wrong-column tokens), so the lookup is non-null.
    final rightTokens = parseOpenPanels(state.uri).right;
    final rightDefs = [for (final token in rightTokens) token.type.def];

    // Narrow focus = the most-recently-opened panel (back-stack top). Sync the
    // recency list against the open panels: append newly-opened keys (in list
    // order), prune closed ones; the merged [left…, right…] order matches the
    // allocator's entry order, so the focus index maps straight through. The sync
    // is idempotent for an unchanged panel set, so a width change never
    // reshuffles panes or adds history. Ephemeral view state, deliberately OUTSIDE
    // the URL (a shared link / refresh has no recency and the allocator falls back
    // to the tree's leaf rule). Consulted in narrow mode (which pane to seat) and
    // in column mode (the just-opened pane is protected from a left↔right parity
    // collapse, #7088). See `routing.instructions.md`.
    //
    // The whole rule — STABLE-identity keying ([_recencyKey]) plus leaf
    // resolution of the recency-top key — lives in [recencyFocusHint], extracted
    // so it is unit-tested against real allocator input (#7104). It mutates
    // [_paneRecency] in place (the shared back-stack) and returns the focus index.
    final focusHint = recencyFocusHint([
      ...leftTokens,
      ...rightTokens,
    ], _paneRecency);

    final layout = PanelAllocator.allocate(
      viewport: viewport,
      isColumnMode: isColumnMode,
      left: leftDefs,
      right: rightDefs,
      railWidth: columnWidth,
      clusterGutter: WorkspaceShell.clusterGutter,
      focusHint: focusHint,
    );

    // The course CARD is drawn: a course panel survived and is not the
    // collapsed one seated above.
    final courseCardVisible = [
      for (var i = 0; i < leftTokens.length; i++)
        if (layout.left[i].vis != PanelVis.hidden && !(courseAtFloor && i == 0))
          leftTokens[i].type,
    ].any((type) => type.isCoursePanel);

    // A card drawn where the bar just was grows out of it (#8866).
    final revealCoursePanel = courseCardVisible && _courseBarWasShowing;
    // Only a bar that was actually SEATED can be grown out of — a card opening
    // where nothing was must not replay the grow (#8866).
    _courseBarWasShowing = courseAtFloor;

    // The narrow focus: the one panel the allocator seats full-screen, if any.
    // [focusedIsRight] distinguishes a right panel (renders under the expanded
    // analytics bar) from a left full-screen surface (collapses the bar).
    PanelTypesEnum? focusedNarrowType;
    var focusedIsRight = false;
    if (!isColumnMode) {
      for (var i = 0; i < leftTokens.length; i++) {
        if (layout.left[i].vis == PanelVis.full) {
          focusedNarrowType = leftTokens[i].type;
          break;
        }
      }
      if (focusedNarrowType == null) {
        for (var i = 0; i < rightTokens.length; i++) {
          if (layout.right[i].vis == PanelVis.full) {
            focusedNarrowType = rightTokens[i].type;
            focusedIsRight = true;
            break;
          }
        }
      }
    }

    int? cavityIndex;
    if (!isColumnMode && focusedNarrowType != null && !focusedIsRight) {
      for (var i = 0; i < leftTokens.length; i++) {
        if (leftTokens[i].type.isCavity &&
            layout.left[i].vis == PanelVis.full) {
          cavityIndex = i;
          break;
        }
      }
    }
    final hasCavity = cavityIndex != null;

    // The floating nav widget shows wherever the narrow chrome does — the bare
    // map or a cavity surface (which includes the activity plan's minimized
    // sheet, #7530) — and is covered by a focused full-screen surface (a
    // room/session, a center-detail page, or a right panel expanding over it).
    final navWidgetVisible =
        !isColumnMode && navRail && (focusedNarrowType == null || hasCavity);

    // The analytics NAV BAR mounts only where it is navigation: over the map,
    // a cavity (including the activity plan's sheet), and an open right panel
    // (which it heads). A full-screen LEFT surface (a chat, a launched
    // session) hosts the header avatar in its own app bar instead, and a
    // center-detail page shows nothing — no floating chrome stacked over page
    // content.
    final analyticsBarVisible =
        !isColumnMode &&
        navRail &&
        (focusedNarrowType == null || hasCavity || focusedIsRight);

    // The narrow left focus that covers the nav widget AND the analytics bar
    // — nothing else of the shell's is drawn, so the bands are painted for it.
    final fullBleedFocus =
        !isColumnMode &&
        focusedNarrowType != null &&
        !focusedIsRight &&
        !hasCavity;

    // Where the left column ends. With `?left=` panels the allocator computes
    // it (the right edge of the last left panel, `leftCovered`); otherwise it's
    // the fixed chrome inset. The center detail tile and the map's left camera
    // padding both begin here so neither can slide under a left panel. Map
    // content on a narrow screen (a course card, an activity plan) rides in a
    // bottom sheet over the FULL map, not a left panel, so the camera uses the
    // whole width; the band the sheet covers is modeled separately as
    // [mapBottomOverlay]. See `routing.instructions.md`.
    final leftInset = hasCavity
        ? 0.0
        : (hasLeftTokens ? layout.mapLeftOverlay : columnWidth);

    // A course panel at its floor is not an open side panel for the map
    // (world-map.instructions.md → Priority matrix): its one-line bar covers
    // only its own band, not the column's full height. So the map keeps the
    // rail as its left overlay and gets the bar's footprint on its own, which
    // cards, mid pins and camera fits keep clear of (#9291). The canvas keeps
    // [leftInset].
    final courseBarSlot = courseAtFloor && layout.left[0].vis != PanelVis.hidden
        ? layout.left[0]
        : null;
    final mapLeftOverlay = courseBarSlot != null ? columnWidth : leftInset;
    final mapPinLeftOverlay = mapPinLeftOverlayFor(
      layout: layout,
      mapLeftOverlay: mapLeftOverlay,
      courseBarShown: courseBarSlot != null,
    );
    final safeAreaPadding = MediaQuery.paddingOf(context);
    final mapCourseBarRect = courseBarSlot == null
        ? null
        : Rect.fromLTWH(
            safeAreaPadding.left + courseBarSlot.left,
            safeAreaPadding.top,
            courseBarSlot.width,
            _courseFloorSlotHeight(context),
          );

    // The narrow activity-plan sheet covers the bottom of the full-width map —
    // the band the left/right overlays don't model. Pad the camera's bottom by
    // the sheet's minimized rest (the height it opens at) so a focused pin
    // lands in the exposed map ABOVE the sheet instead of behind it (#7640;
    // world-map.instructions.md: focusing an activity pans its pin into the
    // exposed map, the Google Maps UX). The band is the minimized cavity
    // height plus the bottom safe
    // area and a margin of breathing room; the sheet carries no rail. An
    // estimate of the resting sheet, deliberately not live-tracked: dragging
    // the sheet (or maximizing it) must not yank the camera. It takes the
    // tallest minimized rest, since the CTA height is only known once the
    // page loads, and a pin a little high still shows.
    var mapBottomOverlay = 0.0;
    if (hasCavity && leftTokens[cavityIndex].type == PanelTypesEnum.activity) {
      mapBottomOverlay =
          ActivitySheetCtaHeight.maxSheetHeight +
          MediaQuery.viewPaddingOf(context).bottom +
          chromeMargin * 2;
    } else if (hasCavity && _tokenIsCoursePreview(leftTokens[cavityIndex])) {
      // The course preview's resting sheet (#7826) — the same estimate-not-
      // live rule as the activity branch above.
      mapBottomOverlay =
          _MobileNavLayerState._coursePreviewRestHeight(
            leftTokens[cavityIndex].param,
          ) +
          MediaQuery.viewPaddingOf(context).bottom +
          chromeMargin * 2;
    }

    // The map actually visible between the open side panels — drives the pin
    // density budget (world_map_pin_budget). A mobile sheet leaves the map
    // full-width (both overlays are 0). Clamped ≥ 0 for tiny viewports.
    final availableVisibleMapWidth = math.max(
      0.0,
      viewport - mapLeftOverlay - layout.mapRightOverlay,
    );

    // Scope the persistent map to the active course (world_v2 context). Set
    // post-frame — the map listens and calls setState, which can't run now.
    // An open course PREVIEW outranks the `?c=` scope (#7826): it is the more
    // deliberate, more recent act, and popping it re-derives the usual scope.
    final previewMapContext = _previewMapContextFor(leftTokens);
    final coursePlanId = activeSpaceId == null
        ? null
        : Matrix.of(
            context,
          ).client.getRoomById(activeSpaceId)?.coursePlan?.uuid;
    final MapContext mapContext =
        previewMapContext ??
        (coursePlanId == null
            ? const WorldMapContext()
            : CourseMapContext(
                coursePlanId,
                spaceId: activeSpaceId,
                missionId: selectedMissionIdFor(state.uri),
              ));
    // A full-screen surface on a narrow screen (a focused panel or a
    // center-detail page) covers the map, so dismiss any lingering map-pin
    // preview — otherwise its [MapPinController] flag would keep the nav
    // widget hidden after backing out. A CAVITY surface leaves the map visible
    // above it, so it does not clear the pin. The map clears its own selection
    // in response. See `routing.instructions.md`.
    final mapCoveredByPanel =
        !isColumnMode && (focusedNarrowType != null && !hasCavity);

    // Route-driven center detail only (a course-wizard step, a public-course
    // preview, a chat archive). The activity plan is a left panel now, not a canvas
    // child (#7385).
    final canvasChild = sideView;

    return _ShellLayout(
      navRail: navRail,
      leftTokens: leftTokens,
      rightTokens: rightTokens,
      allocation: layout,
      canvasChild: canvasChild,
      cavityIndex: cavityIndex,
      hasCavity: hasCavity,
      navWidgetVisible: navWidgetVisible,
      analyticsBarVisible: analyticsBarVisible,
      fullBleedFocus: fullBleedFocus,
      isColumnMode: isColumnMode,
      leftInset: leftInset,
      mapLeftOverlay: mapLeftOverlay,
      mapPinLeftOverlay: mapPinLeftOverlay,
      mapCourseBarRect: mapCourseBarRect,
      mapBottomOverlay: mapBottomOverlay,
      courseAtFloor: courseAtFloor,
      revealCoursePanel: revealCoursePanel,
      availableVisibleMapWidth: availableVisibleMapWidth,
      mapContext: mapContext,
      focusedLeftToken: focusedLeftToken,
      mapCoveredByPanel: mapCoveredByPanel,
    );
  }

  /// Publish this frame's map context, left-panel focus, and (when a narrow
  /// panel covers the map) the cleared pin preview to their controllers. Deferred
  /// to post-frame because each set() drives a listener `setState`, which can't
  /// run during this build.
  void scheduleControllers() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      MapContextController.set(mapContext);
      PanelFocusController.instance.set(focusedLeftToken);
      if (mapCoveredByPanel) WorldMapPinsManager.set(false);
    });
  }
}
