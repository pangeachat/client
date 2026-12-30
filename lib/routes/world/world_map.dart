import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/saved_analytics_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/courses_list_client_extension.dart';
import 'package:fluffychat/features/quests/course_itinerary.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_reload_requests.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/tutorials/tutorial_constants.dart';
import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/map_cover.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/routes/world/world_map_constants.dart';
import 'package:fluffychat/routes/world/world_map_dismissals.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/routes/world/world_map_view.dart';
import 'package:fluffychat/routes/world/world_view_cards.dart';
import 'package:fluffychat/routes/world/world_view_items.dart';
import 'package:fluffychat/routes/world/world_view_markers.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The world map. In world_v2 a single instance is hosted persistently by
/// the app shell ([WorkspaceShell]) as the base layer every section
/// overlays — built once and never remounted on navigation, so tiles,
/// camera, and pins are preserved as you move around the nav.
///
/// Its content is scoped by [MapContextController]: World shows all pins; a
/// selected course shows only that quest's activities and the camera refits
/// to it. Pins are thin (id, title, point); tapping one opens a preview card
/// in place — its thin title shows immediately while the full plan loads
/// behind a shimmer. Star colour reflects Matrix-synced goal progress.
///
/// Split controller/view (the codebase paradigm): [WorldMapController] owns the
/// State — pins, camera animation, search/filter state, and the room-sync
/// derivations — and [WorldMapView] is the stateless render that reads it.
/// Whether the map is on screen behind whatever else is open — the surface
/// every orientation tutorial the map hosts points at.
///
/// **An open left panel does not hide the map.** On a wide screen it is a
/// column BESIDE the persistent map; in single-column mode the section surfaces
/// ride the nav widget's cavity OVER it, map still behind
/// (routing.instructions.md). Requiring nothing to be open was therefore far
/// too strict: the app opens with the chat list showing, so the orientation
/// sequence could not fire on arrival — exactly when a new learner needs it —
/// and surfaced only if they happened to close everything.
///
/// Three things do withhold it:
///  * a **course** panel, because the course tutorial owns that surface and its
///    greeting would contend with this one;
///  * any **right** panel — analytics and friends mean the learner is plainly
///    doing something else;
///  * in single-column mode a **live chat or session**, which draws full-screen
///    over the map. On a wide screen the same panel is just another column.
///
/// [isWorldScope] is required throughout, panels or none: the map step's copy
/// says every activity in the learner's language lives here, which is untrue of
/// a course-scoped map.
bool orientationSurfaceGate({
  required bool isWorldScope,
  required bool mapIsDrawingPins,
  required bool hasRightPanel,
  required Iterable<PanelTypesEnum> leftPanels,
  required bool isSingleColumn,
}) {
  if (!isWorldScope || !mapIsDrawingPins) return false;
  if (hasRightPanel) return false;
  if (leftPanels.any((type) => type.isCourseRelated)) return false;
  if (isSingleColumn && leftPanels.any((type) => type.isRoomPanel)) {
    return false;
  }
  return true;
}

/// Whether the app tour runs before the welcome + map orientation when both
/// are due on the same arrival.
///
/// The tour outranks the map INTRODUCTION — it answers "what now?" after a
/// first finished activity, while the introduction describes a map the learner
/// has by then already used. It never outranks the GREETING: an unseen welcome
/// alongside finished activities means a tutorial reset or an account from
/// before the tutorials shipped, and a tour that opens with "great job finishing your first
/// activity!" before any hello reads as the app misremembering them. The
/// greeting (with the map orientation it fronts) runs first; the tour follows
/// on the next map arrival, which is its own trigger anyway.
bool appTourOutranksOrientation({
  required bool appTourPending,
  required bool welcomePending,
  required bool hasFinishedAnActivity,
}) => appTourPending && !welcomePending && hasFinishedAnActivity;

class WorldMap extends StatefulWidget {
  /// Optional camera override, e.g. to center on an activity's location.
  final LatLng? initialCenter;
  final double? initialZoom;

  /// Optional controller so parents can move the camera after build.
  final MapController? controller;

  /// Logical-pixel width of the nav-rail + left-column overlay the shell
  /// draws *on top* of this full-bleed map. A course camera-fit adds it as
  /// left padding so the fitted content lands in the uncovered area to the
  /// right of the overlay instead of behind it. 0 when nothing overlays it.
  final double leftOverlayWidth;

  /// The part of [leftOverlayWidth] that cards and mid pins keep clear of
  /// ([WorldMapView.pinSafeArea]): all of it while a left panel is open, and
  /// nothing while only the rail is drawn there. The rail is a short bar that
  /// marks its own box ([WorkspaceDock]), so pins may sit on the open map
  /// below it (#10319).
  final double pinLeftOverlayWidth;

  /// Logical-pixel width of a right-docked overlay (the analytics panel). A
  /// course camera-fit adds it as right padding so the fitted content lands in
  /// the uncovered area to the left of the panel. 0 when nothing docks right.
  final double rightOverlayWidth;

  /// Logical-pixel height of a bottom overlay — the narrow activity-plan
  /// sheet at its half-rest state. A focus pan adds it as bottom padding so
  /// the focused pin centers in the exposed map ABOVE the sheet instead of
  /// behind it (#7640). 0 when nothing covers the bottom.
  final double bottomOverlayHeight;

  /// The course context bar's footprint, in map coordinates, while the course
  /// panel rests at its floor on wide; null otherwise. A collapsed course panel
  /// is not seated, so [leftOverlayWidth] leaves it out and only this band is
  /// covered: cards and mid pins are not placed under it, camera fits keep
  /// clear of it, and the course-scope empty-view card sits below it (#9291).
  final Rect? courseBarRect;

  /// Logical-pixel width of the map actually visible between the open side panels
  /// (viewport − left overlay − right overlay). Drives the pin-density budget
  /// ([budgetForWidth]) — how many pins show and how many are large cards — so as
  /// panels open the map thins toward dots. See world-map.instructions.md.
  final double availableVisibleMapWidth;

  /// The `?c=` course context's space id, or null on the world map. With a
  /// course selected the map's top-left slot drops its search overlay (#8736)
  /// — the search bar reading as the map's own control is half of what tells a
  /// scoped map from the world map. WHICH course scopes it is said by the
  /// course panel in the left column, in either of its states (#9037). Fed by
  /// the shell, which owns the route facts.
  final String? courseScopeSpaceId;

  /// When set, the map brings this target into the exposed canvas (the area the
  /// left column and detail panel don't cover) instead of fitting the whole
  /// course — e.g. while an activity's `?activity=` detail panel is open. The
  /// focus kind is open: add a [MapFocus] subclass and one arm in
  /// [WorldMapController._focusPoint] to focus new content (a location, an object).
  final MapFocus? focus;

  const WorldMap({
    super.key,
    this.initialCenter,
    this.initialZoom,
    this.controller,
    this.leftOverlayWidth = 0.0,
    this.pinLeftOverlayWidth = 0.0,
    this.rightOverlayWidth = 0.0,
    this.bottomOverlayHeight = 0.0,
    this.courseBarRect,
    this.availableVisibleMapWidth = 0.0,
    this.courseScopeSpaceId,
    this.focus,
  });

  @override
  WorldMapController createState() => WorldMapController();
}

/// The world map's controller: all of its State (pins, camera glide, search /
/// filter state) plus the logic that maintains it (context loads, room-sync
/// progress derivations, camera fits). [build] returns the stateless
/// [WorldMapView], which reads this controller's view-facing accessors and routes
/// every interaction back to its methods. See world-map.instructions.md.
class WorldMapController extends State<WorldMap>
    with SingleTickerProviderStateMixin {
  final MapController _ownController = MapController();

  /// Debounce for context-driven camera fits: when you click through courses,
  /// the camera waits until you've settled (~2s) before gliding, rather than
  /// snapping on every hop. Re-armed on each request; only the last fires.
  Timer? _fitDebounce;

  /// Coalesces a burst of activity-plan hydrations (many pins resolve their
  /// plans at once) — or of discovered-preview rewrites — into a single signal
  /// recompute, so a session flips to its joinable/joined colour once its seats
  /// are known — notably an invited session, whose role count is unknown until
  /// its plan lands from CMS — and a full one drops its green (#8895).
  Timer? _liveStateRecomputeDebounce;

  /// Whether the pending debounced recompute should also end the L1 shimmer
  /// window: set by a plan hydrate, never by a preview rewrite, and sticky
  /// across the debounce resets a burst causes — so a rewrite landing between
  /// a hydrate and its recompute can't swallow the end.
  bool _endL1WarmupOnRecompute = false;

  /// Drives the smooth camera glide (center + zoom tween) instead of an instant
  /// `fitCamera` snap. Retargets cleanly if a new fit lands mid-flight.
  late final AnimationController _cameraAnimationController;
  LatLng? _camStart;
  LatLng? _camTarget;
  double _camStartZoom = 0;
  double _camTargetZoom = 0;

  Client? _client;

  StreamSubscription<dynamic>? _syncSub;
  StreamSubscription<dynamic>? _courseMissionsSub;
  StreamSubscription? _languageSubscription;
  StreamSubscription? _settingsSubscription;

  /// The resolved display language the current pin set was requested with —
  /// bbox card text is localized to it (#8398), so a settings or language
  /// change that resolves to a different one refetches.
  String? _pinsDisplayLanguage;

  final WorldMapFilterState _filterState = WorldMapFilterState();
  late final WorldMapPinsManager _pinsManager = WorldMapPinsManager(
    onPinsReread: _onPinsReread,
    isMapShowing: () => !_chatCoversMap,
  );

  /// Ticks on every gesture-driven camera move (a user pan/pinch) so the
  /// single-column filter surface can collapse itself out of the way while the
  /// learner explores the map (see [WorldMapMobileFilters]). It is a bare "an
  /// interaction happened" signal — listeners read nothing off the value, only
  /// the change — so it stays independent of the filter state itself. Column
  /// mode ignores it (its filter bar is always open).
  final ValueNotifier<int> mapPanTick = ValueNotifier(0);

  /// The canvas is veiled while the camera is set in one step: the fade the
  /// map makes instead of a pan or a zoom to another city (org course-view
  /// doc). Read by the view's veil.
  final ValueNotifier<bool> mapVeiled = ValueNotifier(false);

  /// How long the veil takes to come and go.
  static const Duration fadeDuration = Duration(milliseconds: 180);

  /// The course and Mission the map last faded to, so a course coming into
  /// context and a Mission picked fade once each, not on every rebuild.
  String? _fadedMissionKey;

  /// The context before the current one, to tell a Mission pick inside a
  /// course from a hop between courses.
  MapContext _lastContext = MapContextController.notifier.value;

  /// Ticks whenever the filtered view could have changed — a filter/query
  /// mutation or a completed pin load — so the shell-built narrow search bar
  /// can re-read [visiblePins] for its empty-view card: this State's own
  /// setState reaches the map and the wide overlay (both built here) but never
  /// the shell's layer. Same bare-tick contract as [mapPanTick].
  final ValueNotifier<int> viewRevision = ValueNotifier(0);

  /// Activities the learner explicitly dismissed from the large-card tier (the
  /// card's X, #7207). A dismissed pin stays fully eligible for mid/small — the
  /// X demotes, it never removes — and without this memory the very next
  /// re-rank would just re-promote the card. Dismissals lapse after
  /// [WorldMapDismissals.ttl] so an X is never a permanent burial (#7245).
  final WorldMapDismissals _dismissals = WorldMapDismissals();

  /// Re-ranks the pins the moment the earliest dismissal lapses, so a card can
  /// return on an otherwise idle map (no pan/zoom/sync to trigger a rebuild).
  Timer? _dismissalExpiryTimer;

  /// Read by the view's tier pass and ranking: these ids never render large
  /// and carry the `dismissed` score penalty while their TTL runs.
  Set<String> get dismissedLargeIds => _dismissals.activeIds(DateTime.now());

  /// True while the camera is actively moving — a pan, pinch, scroll-wheel,
  /// double-tap, rotate, or a programmatic glide. The view freezes every pin/
  /// card's tier and size for the duration instead of recomputing against the
  /// live, still-moving camera bounds, so nothing flickers between tiers
  /// mid-gesture
  bool get isActivelyMoving => _moveSettleTimer?.isActive ?? false;
  Timer? _moveSettleTimer;
  StreamSubscription<MapEvent>? _mapEventSub;

  /// Rebuilds the view, and so places the pins again, once the controls drawn
  /// over the map ([MapPinObstacles]) have held still for
  /// [WorldMapConstants.moveSettle]: a control that appeared, went away, moved
  /// or resized, such as a notice under the search box or a phone sheet the
  /// learner dragged. Waiting for them to settle, like the camera, keeps a
  /// sheet drag from re-tiering the pins every frame.
  Timer? _obstacleSettleTimer;

  void _onMapPinObstaclesChanged() {
    _obstacleSettleTimer?.cancel();
    _obstacleSettleTimer = Timer(WorldMapConstants.moveSettle, () {
      if (!mounted) return;
      setState(() {});
      // What covers the map is an input to [emptyVerdict], which the shell's
      // narrow surfaces read on this tick, as after a camera move.
      viewRevision.value++;
    });
  }

  bool _loadingPins = false;

  /// The latest course pin load, so an older one finishing does not end
  /// [_loadingPins] for it.
  Object? _courseLoadInFlight;
  Timer? _refetchDebounce;

  /// True from an L1 (base-language) change until the activity plans re-hydrate
  /// at the new L1. While true the view freezes the pins on their last-settled
  /// tiers and paints them as a shimmer skeleton (see [WorldMapView]) instead of
  /// letting them flash to `available` and snap back as the signals re-derive.
  /// Cleared by the first plan hydrate ([_onPlanHydrate]) or the
  /// [WorldMapConstants.l1WarmupMax] fallback so it can never stick.
  bool _warmingL1 = false;
  Timer? _warmingTimer;

  @override
  void initState() {
    super.initState();
    _cameraAnimationController = AnimationController(
      vsync: this,
      duration: WorldMapConstants.camGlideDuration,
    )..addListener(_onCamGlideTick);

    _mapEventSub = mapController.mapEventStream.listen(_onMapEvent);

    _loadForContext();

    MapContextController.notifier.addListener(_onContextChange);
    MapCameraFocusRequests.notifier.addListener(_onCameraFocusRequest);
    CourseReloadRequests.notifier.addListener(_onCourseReloadRequest);
    MapPinObstacles.instance.addListener(_onMapPinObstaclesChanged);

    _registerTutorialLaunchers();

    // A veteran's seen-flags may still be being backfilled when the map is
    // already showing pins — the trigger waits for the one evaluation, and its
    // resolution is a re-ask (tutorial_seen_backfill.dart).
    TutorialSeenBackfill.instance.ensureResolved().then(
      (_) => _scheduleOrientationCheck(),
    );

    // Rebuild when a featured large card's full plan hydrates (image + goals),
    // and when the discovered-session previews change under the pins — the
    // start page's revalidate-on-view rewrites them (#8150); both re-gate which
    // sessions are open to join (#8895).
    ActivityPlanRepo.instance.addListener(_onPlanHydrate);
    DiscoveredSessionsCache.instance.addListener(_onDiscoveredPreviewsChanged);
    // Practice outside a session moves Mission XP with no sync behind it, so
    // the ranking re-resolves from the shared XP cache directly.
    MissionXpCache.instance.addListener(_recomputeProgress);

    final user = MatrixState.pangeaController.userController;

    _languageSubscription?.cancel();
    _languageSubscription = user.languageStream.stream.listen((update) {
      if (update.targetLang != _filterState.filter.l2) {
        _setL2(update.targetLang);
      }
      // L1 (base-language) change → open the shimmer window (see [_warmingL1]).
      if (update.prevBaseLang != update.baseLang) {
        _beginL1Warmup();
      }
      _refetchOnDisplayLanguageChange();
      // A teacher's first language ends the language question over the app,
      // which the tutorials wait for (TutorialProgressSource.isEnabled).
      _scheduleOrientationCheck();
    });

    // The "app in target language" toggle arrives as a settings update (the
    // languages themselves are unchanged), but it flips the resolved display
    // language the bbox card text is localized to (#8398) — refetch so search
    // matches what the learner now sees. The server caches per (l2, cefr,
    // limit, l1), so no cache-busting is needed.
    _settingsSubscription?.cancel();
    _settingsSubscription = user.settingsUpdateStream.stream.listen(
      (_) => _refetchOnDisplayLanguageChange(),
    );

    // No settings-driven level default: the Level pill starts at "All levels"
    // and only the learner changes it, so a CEFR settings change never re-seats
    // it (world-map.instructions.md, "Filters").
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Which panels are open is now part of the orientation gate
    // ([_mapSurfaceIsShowing]), so a panel opening or closing has to re-ask.
    // Without this the gate would only be re-evaluated when the map itself
    // happened to redraw — and closing the panel that was withholding the
    // tutorial is precisely a moment when it should appear.
    //
    // Held in a field because dispose must detach it, and reading
    // `GoRouter.of(context)` there is not safe.
    _routeProvider = GoRouter.of(context).routeInformationProvider
      ..removeListener(_scheduleOrientationCheck)
      ..addListener(_scheduleOrientationCheck);
    // Recompute goal/completion state when the user collects a goal or joins a
    // session (room state sync) — recolours pins and updates the filter.
    final client = Matrix.of(context).client;
    if (_client != client) {
      _client = client;
      _recomputeProgress();
      // First build of the objective cache. It can come back empty if the
      // joined-course rooms / their outlines aren't ready yet — the sync listener
      // below rebuilds it when the joined-course set changes (or a prior build
      // resolved nothing), so banding + the gate recover within the session
      // instead of staying blank until a remount (which never happens for this
      // persistent map). The pinged scan runs here and on sync (below) — it
      // surfaces recruit pings on the map and clears each course space's stuck
      // ping badge once consumed (#7366).
      _rebuildObjectiveCache(client);
      _recomputePinged(client);
      _discoverCoursemateSessions(client);
      _loadSessionParticipants(client);
      // A teacher publishing a course's own copy (content-studio) changes that
      // course's Missions: rebuild the outlines (the rebuild check compares
      // copy revisions) and, when it is the course on screen, its markers.
      _courseMissionsSub?.cancel();
      _courseMissionsSub = client.onRoomState.stream
          .where((u) => u.state.type == PangeaEventTypes.courseMissions)
          .listen((u) => _onCourseMissionsChange(client, u.roomId));
      _syncSub?.cancel();
      _syncSub = client.onSync.stream
          .where((s) => s.hasRoomUpdate)
          .rateLimit(const Duration(seconds: 2))
          .listen((_) {
            if (!mounted) return;
            _recomputeProgress();
            _maybeRebuildObjectiveCache(client);
            _recomputePinged(client);
            _discoverCoursemateSessions(client);
            _loadSessionParticipants(client);
            // Keep the "can't start" count live: a new invite/join changes the
            // members available to fill roles, so re-fetch (rate-limited by this
            // handler) — a dimmed pin un-dims once enough people are in.
            _refreshCourseAvailableParticipants();
          });
    }

    // Seed the settings-fixed language filter once the user controller is
    // available. The three pills are NOT pre-seeded — they start at "All" — so
    // there is no CEFR default to apply here (world-map.instructions.md).
    if (!_filterState.filter.filterDefaultsApplied) {
      final l2 = MatrixState.pangeaController.userController.userL2;
      _filterState.applyDefaults(l2: l2);
    }
  }

  /// The last activity the camera centred on ([focusedActivityId])
  String? _lastFocusedActivityId;

  @override
  void didUpdateWidget(covariant WorldMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Re-center when the focused activity changes or the exposed canvas resizes
    // (a panel opened/closed), so the selection stays in the visible map area.
    // A focus change is a deliberate target move (an activity opened, or a
    // session resumed into its room) and glides immediately; an overlay-width
    // change is layout-driven (panels opening or closing), so it debounces —
    // rapid open/close coalesces into one settled glide instead of jerking on
    // every step. See routing.instructions.md.
    //
    // The focus token stays null when resuming into a live room (a `room:`
    // token, #7257), so compare the *resolved* focused id ([focusedActivityId],
    // which reads that room back to its activity) — not just [widget.focus].
    final resolvedId = focusedActivityId;
    if (oldWidget.focus != widget.focus ||
        resolvedId != _lastFocusedActivityId) {
      _lastFocusedActivityId = resolvedId;
      _fitToContext();
    } else if (oldWidget.leftOverlayWidth != widget.leftOverlayWidth ||
        oldWidget.rightOverlayWidth != widget.rightOverlayWidth ||
        oldWidget.bottomOverlayHeight != widget.bottomOverlayHeight) {
      _fitToContext(debounce: true);
    }
  }

  /// The page's own retry reads the same outline, so these share its read. The
  /// objective cache too: it lacks a course whose outline failed, and the map
  /// picks the Can-Do to show from it.
  void _onCourseReloadRequest() {
    final client = _client;
    if (!mounted || client == null) return;
    if (MapContextController.notifier.value is! CourseMapContext) return;
    _rebuildObjectiveCache(client, queue: true);
    _loadForContext(debounceFit: true);
  }

  void _onCourseMissionsChange(Client client, String roomId) {
    if (!mounted) return;
    _maybeRebuildObjectiveCache(client);
    final courseRoom = this.courseRoom;
    if (courseRoom == null || courseRoom.id != roomId) return;
    if (courseRoom.courseListRules.revision ==
        _pinsManager.courseScopedCopyRevision) {
      return;
    }
    _loadForContext();
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    _courseMissionsSub?.cancel();
    _languageSubscription?.cancel();
    _settingsSubscription?.cancel();
    _refetchDebounce?.cancel();
    _warmingTimer?.cancel();
    _fitDebounce?.cancel();
    _liveStateRecomputeDebounce?.cancel();
    _dismissalExpiryTimer?.cancel();
    _moveSettleTimer?.cancel();
    _obstacleSettleTimer?.cancel();
    _mapEventSub?.cancel();
    mapPanTick.dispose();
    viewRevision.dispose();
    _cameraAnimationController.dispose();
    MapContextController.notifier.removeListener(_onContextChange);
    MapCameraFocusRequests.notifier.removeListener(_onCameraFocusRequest);
    mapVeiled.dispose();
    CourseReloadRequests.notifier.removeListener(_onCourseReloadRequest);
    MapPinObstacles.instance.removeListener(_onMapPinObstaclesChanged);
    ActivityPlanRepo.instance.removeListener(_onPlanHydrate);
    DiscoveredSessionsCache.instance.removeListener(
      _onDiscoveredPreviewsChanged,
    );
    MissionXpCache.instance.removeListener(_recomputeProgress);
    _routeProvider?.removeListener(_scheduleOrientationCheck);
    _unregisterTutorialLaunchers();
    // Reset the process-global so a pin selected at teardown (e.g. logging out
    // with a pin sheet up) can't strand a stale `true` that would hide the bottom
    // nav at the bare map on the next mount. See `routing.instructions.md`.
    WorldMapPinsManager.set(false);
    _pinsManager.dispose();
    super.dispose();
  }

  MapController get mapController => widget.controller ?? _ownController;

  bool get isWorld => MapContextController.notifier.value is! CourseMapContext;

  /// Whether the world view is zoomed into a city ([WorldMapConstants.cityZoom]),
  /// where its open sessions and the learner's played activities show.
  bool get zoomedIntoCity {
    try {
      return mapController.camera.zoom >= WorldMapConstants.cityZoom;
    } catch (_) {
      return false; // camera not laid out yet: the world overview
    }
  }

  /// The world view proper: outside any course and above the cities, where
  /// the map shows cities and ships, and nothing else (org world-view doc).
  bool get worldOverview => isWorld && !zoomedIntoCity;

  /// Whether the last camera settle was inside a city, to rebuild when the
  /// view crosses [WorldMapConstants.cityZoom].
  bool _wasZoomedIntoCity = false;
  double _lastWorldMaxZoom = WorldMapConstants.maxZoom;

  /// The learner's joined courses in their selected target language, as the
  /// world view reads them: a city shows only with activities in that
  /// language, so a course in another language puts nothing on the world view
  /// (world-map.instructions.md, "What appears on the map").
  List<CourseTripView> get _joinedTrips {
    final now = DateTime.now();
    return [
      for (final room in _client?.joinedCourseRooms ?? const <Room>[])
        if (CourseLanguageScope.courseInTargetLanguage(room))
          CourseTripView(
            roomId: room.id,
            name: room.getLocalizedDisplayname(),
            copy: room.courseMissions,
            position: room.coursePosition,
            openMissionIds: _openMissionIdsFor(room, now),
          ),
    ];
  }

  /// The Missions open to the learner on [room]'s trip, by the course page's
  /// own rule from the record and the shared progression (null: nothing is
  /// closed, or progress is not known yet, so nothing locks on a guess).
  Set<String>? _openMissionIdsFor(Room room, DateTime now) {
    final copy = room.courseMissions;
    if (copy == null) return null;
    final progress = _pinsManager.progression.forCourse(room.id);
    final userId = _client?.userID;
    return CourseItinerary.openMissionIdsOf(
      copy: copy,
      now: now,
      progressResolved: progress != null,
      anchorId: progress?.anchorMissionId,
      completedIds: {
        if (progress != null)
          for (final entry in progress.rollup.entries)
            if (entry.value.satisfied) entry.key,
      },
      reopenedIds: userId == null ? const {} : room.missionsOpenedFor(userId),
    );
  }

  /// How far the world map zooms (org world-view doc): to just under the
  /// city zoom anywhere, and all the way in only over a city where the
  /// learner has a course. A course-scoped map is not capped.
  double get worldMaxZoom {
    if (!isWorld) return WorldMapConstants.maxZoom;
    final LatLng center;
    try {
      center = mapController.camera.center;
    } catch (_) {
      return WorldMapConstants.worldZoomCap;
    }
    for (final city in (_lastWorldView ?? worldView).cities) {
      if (!city.aboard) continue;
      if (const Distance().as(LengthUnit.Kilometer, center, city.point) <=
          WorldMapConstants.ownCityRadiusKm) {
        return WorldMapConstants.maxZoom;
      }
    }
    return WorldMapConstants.worldZoomCap;
  }

  /// The public catalog's courses in the learner's target language, as
  /// ships beside their own (org world-view doc). Read in pages of 100 and
  /// kept until the language changes or it is a minute old; a failed read
  /// is reported and keeps the last list, so the world view never loses its
  /// ships to one bad request.
  List<CourseTripView> _publicTrips = const [];
  Map<String, PublicCoursesChunk> _publicCoursesByRoom = const {};
  String? _publicTripsL2;
  DateTime? _publicTripsAt;
  Future<void>? _publicTripsLoad;
  static const _publicTripsMaxAge = Duration(minutes: 1);

  void _ensurePublicTripsFresh() {
    final client = _client;
    final l2 = MatrixState.pangeaController.userController.userL2Code;
    if (client == null || l2 == null || _publicTripsLoad != null) return;
    final fresh =
        _publicTripsL2 == l2 &&
        _publicTripsAt != null &&
        DateTime.now().difference(_publicTripsAt!) < _publicTripsMaxAge;
    if (fresh) return;
    _publicTripsLoad = client
        .allPublicCourses(l2)
        .then((courses) {
          _publicCoursesByRoom = {
            for (final course in courses) course.room.roomId: course,
          };
          _publicTrips = [
            for (final course in courses)
              CourseTripView(
                roomId: course.room.roomId,
                name: course.room.name ?? '',
                copy: course.courseMissions,
                position: course.coursePosition,
                aboard: false,
              ),
          ];
          _publicTripsL2 = l2;
          _publicTripsAt = DateTime.now();
          if (mounted) setState(() {});
        })
        .catchError((Object e, StackTrace s) {
          ErrorHandler.logError(e: e, s: s, data: {'target_language': l2});
          _publicTripsAt = DateTime.now();
          _publicTripsL2 = l2;
        })
        .whenComplete(() => _publicTripsLoad = null);
  }

  /// Every course the world view draws: the learner's own, then the public
  /// catalog's, one ship per room ([mergeTrips]).
  List<CourseTripView> get _courseTrips {
    _ensurePublicTripsFresh();
    return mergeTrips(_joinedTrips, _publicTrips);
  }

  /// The learner's courses and the public catalog's as ships at the city
  /// each trip has reached, and the cities along those trips, sized by the
  /// XP earned there and stamped where they have played; read once per
  /// build.
  ({List<WorldShip> ships, List<WorldCity> cities}) get worldView =>
      _lastWorldView = worldViewOf(
        _courseTrips,
        _pinsManager.xpByActivity,
        DateTime.now(),
      );

  /// The world view's ships matching the search, by the course search's
  /// one match and order ([rankCoursesByName]); empty with no query.
  List<WorldShip> get worldShipMatches {
    final query = filter.query.trim();
    if (query.isEmpty) return const [];
    return rankCoursesByName(
      (_lastWorldView ?? worldView).ships,
      query,
      name: (ship) => ship.name,
      members: (ship) =>
          _client?.getRoomById(ship.roomId)?.summary.mJoinedMemberCount ??
          _publicCoursesByRoom[ship.roomId]?.room.numJoinedMembers ??
          0,
      joinRule: (ship) => _publicCoursesByRoom[ship.roomId]?.room.joinRule,
    );
  }

  /// The world view as drawn: a search narrows the ships to the courses it
  /// matches, as it narrows the pins in a course; the cities stay, since
  /// they are the map, not the results.
  ({List<WorldShip> ships, List<WorldCity> cities}) get worldViewShown {
    final view = worldView;
    if (filter.query.trim().isEmpty) return view;
    final matching = {for (final ship in worldShipMatches) ship.roomId};
    return (
      ships: [
        for (final ship in view.ships)
          if (matching.contains(ship.roomId)) ship,
      ],
      cities: view.cities,
    );
  }

  /// The last [worldView] built. [worldMaxZoom] runs on every frame of a pan,
  /// and building the view there would parse every course's record per
  /// frame; the cities a learner can zoom into change only with what a build
  /// already reads.
  ({List<WorldShip> ships, List<WorldCity> cities})? _lastWorldView;

  /// The world view's one open card: a city's or a ship's (org world-view
  /// doc). Tapping a city or ship opens its card; the X, or opening another,
  /// closes it. Leaving the world view drops it.
  WorldCity? selectedWorldCity;
  WorldShip? selectedWorldShip;

  void selectWorldCity(WorldCity city) {
    setState(() {
      selectedWorldCity = city;
      selectedWorldShip = null;
    });
    _bringCardIntoView(city.point);
  }

  void selectWorldShip(WorldShip ship) {
    setState(() {
      selectedWorldShip = ship;
      selectedWorldCity = null;
    });
    _bringCardIntoView(ship.point);
  }

  /// A card stands above its point, so the point glides to where the card
  /// fits under the top chrome: a pure pan at the current zoom, like the
  /// focus glide for an activity.
  void _bringCardIntoView(LatLng point) {
    final padding = _exposedCanvasPadding;
    _animateFit(
      CameraFit.coordinates(
        coordinates: [point],
        padding: padding.copyWith(
          top: padding.top + WorldViewCardFrame.height + WorldShipMarker.height,
          left: padding.left + WorldViewCardFrame.width / 2,
          right: padding.right + WorldViewCardFrame.width / 2,
        ),
        maxZoom: mapController.camera.zoom,
      ),
      anchor: point,
    );
  }

  void dismissWorldCard() => setState(() {
    selectedWorldCity = null;
    selectedWorldShip = null;
  });

  /// The activities the city card shows for [city] ([activityIdsAtCity]).
  List<String> activityIdsAt(WorldCity city) =>
      activityIdsAtCity(_courseTrips, city.key);

  /// What [ship]'s card says: from the joined room when the learner is
  /// aboard, else from the public catalog's entry.
  WorldShipInfo shipInfo(WorldShip ship) {
    final chunk = _publicCoursesByRoom[ship.roomId];
    final room = _client?.getRoomById(ship.roomId);
    if (ship.aboard && room != null) {
      final admins = [
        for (final user in room.getParticipants())
          if (user.membership == Membership.join &&
              user.powerLevel >= SpaceConstants.powerLevelOfAdmin &&
              user.id != BotName.byEnvironment)
            user.calcDisplayname(),
      ];
      return WorldShipInfo(
        name: ship.name,
        cityName: ship.cityName,
        admins: admins,
        institution: (room.courseInstitution ?? chunk?.institution)?.name,
        members: room.summary.mJoinedMemberCount,
        description: room.topic,
        aboard: true,
        joinOutright: true,
      );
    }
    return WorldShipInfo(
      name: ship.name,
      cityName: ship.cityName,
      admins: chunk?.adminNames ?? const [],
      institution: chunk?.institution?.name,
      members: chunk?.room.numJoinedMembers,
      description: chunk?.room.topic,
      aboard: false,
      joinOutright: chunk?.room.joinRule == JoinRules.public.name,
    );
  }

  /// Brings the world view down into [city] with a fade, where its sessions
  /// and the learner's played activities show.
  void fadeToCity(WorldCity city) {
    dismissWorldCard();
    _fadeFit(
      CameraFit.coordinates(
        coordinates: [city.point],
        padding: _exposedCanvasPadding,
        maxZoom: WorldMapConstants.cityFocusZoom,
      ),
    );
  }

  /// The joined course space a course-scoped map is showing
  /// ([WorldMapClientExtension.joinedCourseFor]).
  Room? get courseRoom =>
      _client?.joinedCourseFor(MapContextController.notifier.value);

  /// The learner's own live room for [activityId] on this map: a
  /// discussion's from their standing in the course on show
  /// ([courseRoom]), else their own session room
  /// ([WorldMapClientExtension.activeActivityInstance], which skips discussion
  /// rooms). What an ongoing pin's card, row and unread bubble read.
  Room? ownLiveRoom(String activityId) {
    final client = _client;
    if (client == null) return null;
    return client
            .discussionStandingFor(activityId, courseId: courseRoom?.id)
            .activeRoom ??
        client.activeActivityInstance(activityId);
  }

  /// The id of the activity the detail panel is focused on, or null. Focus is
  /// the persistent "I'm working with this one" state (its panel is open and the
  /// camera settled on it); it drives a distinct focus marker on the pin at
  /// whatever tier it sits, and survives zoom/pan, clearing only when the panel
  /// closes or another activity is focused. Derived from [widget.focus] (the
  /// `?activity=` token via `mapFocusFor`), falling back to [_roomPanelActivityId]
  /// for a resumed session, so it auto-clears when the focus signal changes. See
  /// world-map.instructions.md ("Focus").
  String? get focusedActivityId =>
      focusedActivityIdOf(widget.focus) ?? _roomPanelActivityId;

  /// The activity behind an open room panel, when that room is one of the
  /// learner's own activity sessions — the "resume" path opens the live
  /// chat as a `room:` token, not an `activity:` one, so [widget.focus] is null
  /// there. Resolving the room back to its activity keeps the pin focused (glow)
  /// and the camera centred on it, so a resumed session behaves like any other
  /// selection. Null when no room panel is open or the room isn't an activity session / isn't known to the client yet.
  String? get _roomPanelActivityId {
    try {
      final roomId = activeRoomIdFromPanels(
        GoRouter.of(context).routeInformationProvider.value.uri,
      );
      if (roomId == null) return null;
      return client?.getRoomById(roomId)?.activityId;
    } catch (_) {
      return null;
    }
  }

  MapFocus? get _focusForCamera {
    final id = focusedActivityId;
    return id == null ? null : ActivityFocus(id);
  }

  /// The activity id a [MapFocus] focuses, or null for a non-activity / absent
  /// focus. Pure so the focus-marker resolution is unit-testable without pumping
  /// the map (#7349). Exhaustive over the sealed [MapFocus]: a new focus kind
  /// that isn't an activity simply yields null here.
  @visibleForTesting
  static String? focusedActivityIdOf(MapFocus? focus) => switch (focus) {
    ActivityFocus(:final activityId) => activityId,
    _ => null,
  };

  Client? get client => _client;
  bool get loadingPins => _loadingPins;

  /// Whether the L1 shimmer window is active.
  bool get warmingPins => _warmingL1;

  WorldMapFilter get filter => _filterState.filter;
  Map<String, PinSignals> get signals => _pinsManager.signals;
  bool isTranslating(QuestActivityCard card, ActivityPlanModel? plan) =>
      _pinsManager.isTranslating(card, plan);
  int? get courseAvailableParticipants =>
      _pinsManager.courseAvailableParticipants;
  ProgressionResolution get progression => _pinsManager.progression;

  /// The pins actually shown: the loaded set narrowed by the active CEFR band,
  /// party-size and status filters, and free-text query. Applied in BOTH
  /// scopes (#7716) — a course scope only decides which items compete, not
  /// whether the learner can refine them (world-map.instructions.md). The one
  /// scope-dependent term is the settings-fixed language, applied on the world
  /// map only; see [WorldMapFilterState.include].
  List<QuestActivityCard> get visiblePins {
    // Outside any course the map shows cities and ships, not activities
    // (org world-view doc); zoomed into a city it shows the city's open
    // sessions and the activities the learner has played there.
    if (worldOverview) return const [];
    final filtered = _pinsManager.filteredPins(
      (c) => _filterState.include(
        c,
        _pinsManager.displayStateOf(c),
        applyLanguage: isWorld,
      ),
    );
    if (isWorld) {
      return [
        for (final c in filtered)
          if (_pinsManager.displayStateOf(c) != ActivityPinState.available) c,
      ];
    }
    return _onShow(filtered);
  }

  /// [pins] narrowed to the Mission on show: a joined course's map shows
  /// only that one — the one picked in the stars, else the current one.
  /// Nothing from another Mission, live sessions and the learner's own
  /// included; a coursemate's ping elsewhere shows as a bell on that
  /// Mission's star instead. Unchanged where no Mission is on show.
  List<QuestActivityCard> _onShow(List<QuestActivityCard> pins) {
    final mission = selectedMissionId;
    if (mission == null) return pins;
    return [
      for (final c in pins)
        if (c.learningObjectiveRefs.contains(mission)) c,
    ];
  }

  /// The Mission a joined course's map is narrowed to: the one picked in the
  /// URL, else the course's current Mission. Null on the world map, in a
  /// preview, and before the course's progression or outline resolves.
  String? get selectedMissionId {
    final mapContext = MapContextController.notifier.value;
    if (mapContext is! CourseMapContext ||
        mapContext is CoursePreviewMapContext) {
      return null;
    }
    return _pinsManager.selectedMissionFor(mapContext);
  }

  /// The activities the learner has a saved session of — where the map draws
  /// its completed stamps.
  Set<String> get savedActivityIds => _pinsManager.savedActivityIds;

  /// The words the learner used most across their saved sessions of
  /// [activityId], up to [limit] — what a completed stamp on the map webs out
  /// under [kStampWordWeb]. Read from the summaries saved with the sessions.
  List<String> stampWordsFor(String activityId, {int limit = 5}) {
    final client = _client;
    final userId = client?.userID;
    if (client == null || userId == null) return const [];
    final archive = client.ownAnalyticsRoomLocalByL2?.archivedActivities ?? [];
    final xpByLemma = <String, int>{};
    for (final room in archive) {
      if (room.activityId != activityId) continue;
      final usages = room.activitySummaryAnalytics?.constructs[userId]?.usages;
      if (usages == null) continue;
      for (final usage in usages.values) {
        if (usage.identifier.type != ConstructTypeEnum.vocab) continue;
        final lemma = usage.identifier.lemma;
        xpByLemma[lemma] = (xpByLemma[lemma] ?? 0) + usage.totalXP;
      }
    }
    final ranked = xpByLemma.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in ranked.take(limit)) e.key];
  }

  /// Why the view shows no matches — the empty-view card's diagnosis
  /// ([MapEmptyVerdict]), shared by the wide overlay and the narrow bar so the
  /// card's message and remedy always agree with the map. Only pins with
  /// coordinates count anywhere here: a match that can never render can't be
  /// revealed by any remedy the card offers.
  MapEmptyVerdict get emptyVerdict {
    if (loadingPins || worldOverview) return MapEmptyVerdict.none;
    final loaded = visiblePins.where((c) => c.point != null).toList();
    if (loaded.isNotEmpty) {
      // Matches exist under the current filters/query — the verdict is about
      // WHERE they are: any the learner can see means no card; all off
      // screen, or under what the app draws over the map, means the card and
      // its way to them (#10372; the loaded set can exceed the viewport — the
      // bbox fetch currently returns the whole catalog).
      final cover = _mapCover;
      if (cover == null) return MapEmptyVerdict.none; // no layout: no verdict
      final camera = mapController.camera;
      final worldWidth = WorldMapConstants.worldWidthAt(camera.zoom);
      return loaded.any(
            (c) => cover.showsOnAnyCopy(
              camera.latLngToScreenOffset(c.point!),
              worldWidth,
            ),
          )
          ? MapEmptyVerdict.none
          : MapEmptyVerdict.matchesOffscreen;
    }
    // Nothing passes anywhere loaded: diagnose the excluder. If the pills are
    // it (matches exist ignoring them), widening fixes it by construction.
    // Counted within the Can-Do on show, like [visiblePins]: a Can-Do with
    // no placed activity is empty, not filtered, whatever the rest of the
    // course holds.
    final ignoringPills = _onShow(
      _pinsManager.filteredPins(
        (c) =>
            c.point != null &&
            _filterState.matchesIgnoringPills(c, applyLanguage: isWorld),
      ),
    );
    if (ignoringPills.isNotEmpty) return MapEmptyVerdict.filtersHideMatches;
    return filter.query.trim().isNotEmpty
        ? MapEmptyVerdict.noSearchMatches
        : MapEmptyVerdict.noActivities;
  }

  /// What covers the map now ([MapCover]): the open side panels, the course
  /// bar and every control drawn over it ([MapPinObstacles]), read from the
  /// last frame's layout. Null before the map's first layout.
  MapCover? get _mapCover {
    final mapBox = context.findRenderObject();
    if (mapBox is! RenderBox || !mapBox.hasSize) return null;
    final Size mapSize;
    try {
      mapSize = mapController.camera.nonRotatedSize;
    } catch (_) {
      return null; // camera not laid out yet
    }
    return MapCover(
      area: WorldMapView.pinSafeArea(
        mapSize: mapSize,
        padding: MediaQuery.paddingOf(context),
        leftOverlayWidth: widget.pinLeftOverlayWidth,
        rightOverlayWidth: widget.rightOverlayWidth,
      ),
      covered: [
        ?widget.courseBarRect,
        // The map fills this widget, so its box is the camera's space.
        ...MapPinObstacles.instance.rectsIn(mapBox),
      ],
    );
  }

  /// The empty-view card's "Zoom out": moves the camera to the view that
  /// puts the most matching pins in the part of the map nothing covers
  /// ([WorldMapConstants.revealCamera]). The world map goes all the way out,
  /// as [resetToWorld] does; a course's map stays near its zoom, since its
  /// pins are the only ones that count there. With nothing to bring into
  /// view (no match loaded, or no layout yet) it is [resetToWorld].
  void revealMatches() {
    final cover = _mapCover;
    final target = cover == null
        ? null
        : WorldMapConstants.revealCamera(
            mapSize: mapController.camera.nonRotatedSize,
            cover: cover,
            points: _matchPoints,
            preferredZoom: isWorld ? minZoom : mapController.camera.zoom,
            minZoom: minZoom,
          );
    if (target == null) return resetToWorld();
    _animateCameraTo(target.center, target.zoom);
  }

  int? activityXpEarned(String activityId) =>
      _pinsManager.activityXpEarned(activityId);

  /// The activity's resolved display state / star tier — delegated to the pins
  /// manager so the view and the Status filter read one source (reuse).
  ActivityPinState displayStateOf(QuestActivityCard c) =>
      _pinsManager.displayStateOf(c);
  ActivityStarLevel starLevelOf(QuestActivityCard c) =>
      _pinsManager.starLevelOf(c);

  /// Activity ids the learner has earned at least one star in — the trail the
  /// ranking reserves slots for (world-map.instructions.md, "Goal Progress").
  Set<String> get progressedActivityIds => _pinsManager.progressedActivityIds;

  /// The learner has **no finished activity yet** — the condition under which
  /// the ranking deprioritizes 3+ role activities (#7435). Starting or joining
  /// one is deliberately not enough (#7999): a learner who opens an activity and
  /// goes back to exploring the map hasn't yet learned what activities are, and
  /// would otherwise be shown 3+ role pins they can't fill. Cheap read over
  /// `client.rooms`, once per (debounced) re-rank. Null client → false (no
  /// penalty).
  bool get isNewLearner => _client?.hasAnyFinishedActivitySession == false;

  /// A plan landing from CMS fires no room sync, so the sync-driven recompute
  /// never re-derives seats for it — why an invited session (its role count
  /// known only once the plan hydrates) never flipped to joinable. A hydrate is
  /// also what the L1 shimmer window waits for.
  void _onPlanHydrate() => _scheduleLiveStateRecompute(endL1Warmup: true);

  /// The discovered previews were rewritten — by a discovery pass, or by the
  /// start page's revalidate-on-view (#8150) — which fires no room sync either,
  /// and a session that hydrated (or was rewritten) as full must drop its green
  /// (#8895). Not a hydrate, so it never ends the shimmer window early.
  void _onDiscoveredPreviewsChanged() => _scheduleLiveStateRecompute();

  /// Recompute the signals, debounced so a burst of hydrations or rewrites
  /// coalesces into one pass.
  void _scheduleLiveStateRecompute({bool endL1Warmup = false}) {
    _endL1WarmupOnRecompute |= endL1Warmup;
    _liveStateRecomputeDebounce?.cancel();
    _liveStateRecomputeDebounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _recomputeProgress();
      if (!_endL1WarmupOnRecompute) return;
      _endL1WarmupOnRecompute = false;
      // Signals are fresh now, so end any open L1 shimmer window (no-op else).
      _endL1Warmup();
    });
  }

  /// Open the shimmer window and arm its fallback timer.
  void _beginL1Warmup() {
    _warmingTimer?.cancel();
    _warmingTimer = Timer(WorldMapConstants.l1WarmupMax, _endL1Warmup);
    if (!_warmingL1 && mounted) setState(() => _warmingL1 = true);
  }

  void _endL1Warmup() {
    _warmingTimer?.cancel();
    if (_warmingL1 && mounted) setState(() => _warmingL1 = false);
  }

  void _recomputeProgress() {
    final client = _client;
    if (client == null) return;
    _pinsManager.recomputeProgress(client, course: courseRoom);
    if (mounted) _pinsChanged();
    // The Mission on show may only now be known (the course's progression
    // resolved) or have moved (a Mission completed opens the next).
    try {
      _fadeToMissionOnShow();
    } catch (_) {
      // Camera not laid out yet; the context fit fades when it is.
    }
  }

  /// Refresh the course participant count that dims `available` pins: course
  /// scope with a joined room → fetch it; otherwise clear. Rebuilds only when
  /// the count actually changes, so it's cheap to call on every sync — a new
  /// invite/join updates it within the sync rate-limit window.
  Future<void> _refreshCourseAvailableParticipants() async {
    final client = _client;
    if (client == null) return;
    final courseRoom = this.courseRoom;
    final before = _pinsManager.courseAvailableParticipants;
    if (courseRoom == null) {
      _pinsManager.clearCourseAvailableParticipants();
    } else {
      await _pinsManager.loadCourseAvailableParticipants(courseRoom);
    }
    if (mounted && _pinsManager.courseAvailableParticipants != before) {
      setState(() {});
    }
  }

  Future<void> _rebuildObjectiveCache(
    Client client, {
    bool queue = false,
  }) async {
    await _pinsManager.rebuildObjectiveCache(client, queue: queue);
    if (!mounted) return;
    _pinsChanged();
    // A just-joined course's progression resolves here first, so its map
    // fades to the Mission on show now rather than at the next sync.
    try {
      _fadeToMissionOnShow();
    } catch (_) {
      // Camera not laid out yet; the context fit fades when it is.
    }
  }

  Future<void> _maybeRebuildObjectiveCache(Client client) async {
    if (_pinsManager.shouldRebuildObjectiveCache(client)) {
      return _rebuildObjectiveCache(client);
    }
  }

  /// Best-effort pinged detection: scan joined course spaces' recent messages
  /// for the host's recruit ping (carries `pangea.activity.id`), within a day.
  /// A ping leaves no persistent room state, so this proxy is intentionally
  /// approximate — its efficacy is worth watching (world-map.instructions.md).
  Future<void> _recomputePinged(Client client) async {
    // Derived here, after the scan's awaits, so the signals read the scope
    // current NOW rather than the one the scan started under (#9026).
    if (await _pinsManager.recomputePinged(client)) _recomputeProgress();
  }

  /// Refill the member lists the map's seat math and participant rows read —
  /// see [WorldMapPinsManager.loadSessionParticipants] (#8045). Runs on the
  /// same triggers as discovery: once on attach, then draining on sync.
  Future<void> _loadSessionParticipants(Client client) async {
    if (!await _pinsManager.loadSessionParticipants(client)) return;
    // Members decide both halves of a live large card — the ongoing
    // pending/active split (seats remaining) and the avatar row itself — so a
    // fill has to re-derive signals, not just repaint.
    if (mounted) _recomputeProgress();
  }

  /// The pass writes [DiscoveredSessionsCache], whose listener schedules the
  /// (debounced) signal recompute that colours a newly found session's pin. No
  /// explicit recompute here: it would rebuild the map twice per pass, and a
  /// failed read leaves nothing changed to recompute for.
  Future<void> _discoverCoursemateSessions(Client client) =>
      _pinsManager.discoverCoursemateSessions(client);

  void _onContextChange() {
    // Reset the map-pin global and reload pins when the map re-scopes (e.g.
    // entering a course), then refit. The camera fit is debounced so clicking
    // through courses doesn't snap the camera on every hop — it glides only after
    // you've settled on one. Picking a Mission inside the same course is one
    // deliberate act, so its fade is not held back (org course-view doc).
    final previous = _lastContext;
    final next = MapContextController.notifier.value;
    _lastContext = next;
    final missionPick =
        previous is CourseMapContext &&
        next is CourseMapContext &&
        previous.coursePlanId == next.coursePlanId &&
        previous.spaceId == next.spaceId &&
        previous.missionId != next.missionId;
    if (mounted) {
      WorldMapPinsManager.set(false);
    }
    // The scope decides which discovered sessions may colour a pin (#9026), so
    // re-derive the signals now rather than on the next sync tick — entering a
    // course must not flash another course's session as joinable first.
    _recomputeProgress();
    _loadForContext(debounceFit: !missionPick);
    // Leaving a course for the world fades back out to the whole world (Will,
    // 2026-10-29): the same view the reset button gives, under the veil.
    if (previous is CourseMapContext && next is WorldMapContext) {
      _fadeToWorld();
    }
  }

  /// Fades the map out to the world view ([resetToWorld]'s target) instead of
  /// gliding there from a city.
  void _fadeToWorld() {
    _dropGlideInFlight();
    mapVeiled.value = true;
    Future<void>.delayed(fadeDuration, () {
      if (!mounted) return;
      try {
        mapController.move(_worldResetCenter(), minZoom);
      } catch (_) {
        // Camera not laid out yet; the world load places it.
      }
      mapVeiled.value = false;
    });
  }

  /// Load the pins for the active map context. A selected course shows that
  /// quest's activities (context-bound). World shows a personalized,
  /// viewport-bounded set via the bbox endpoint — that needs camera bounds, so
  /// the World load runs from [loadWorldPins] (here when the camera is ready,
  /// and from onMapReady / onPositionChanged).
  Future<void> _loadForContext({bool debounceFit = false}) async {
    final mapContext = MapContextController.notifier.value;
    switch (mapContext) {
      case CourseMapContext():
        // The course's own list scopes this view's markers and ranking: a
        // joined course's copy (content-studio), or a previewed course's from
        // its room preview (client#9848); a course with none it can read shows
        // no markers, and a plan picked in "Start my own" shows the plan's
        // selections.
        final courseRoom = this.courseRoom;
        final rules =
            courseRoom?.courseListRules ??
            (mapContext is CoursePreviewMapContext
                ? mapContext.listRules
                : CourseListRules.none);
        _ensureScopedCourseOutline(mapContext, rules, courseRoom?.id);
        // Until the course's pins land, the pins held are the last scope's or
        // none, and [emptyVerdict] must not diagnose those.
        final load = _courseLoadInFlight = Object();
        if (mounted) setState(() => _loadingPins = true);
        try {
          final loaded = await _pinsManager.loadCourseScopedPins(
            mapContext.coursePlanId,
            rules: rules,
            // Joined-member reads may include the quest owner's private
            // activities (membership-verified server-side); not joined →
            // null → public rows only.
            courseRoomId: courseRoom?.id,
          );

          if (!mounted || !loaded) return;
          // Same as the world load: a fresh set decides whether the chosen
          // level has content, so re-resolve before the pins render.
          setState(_resolveCefrFallback);
          viewRevision.value++;

          // A preview fits as soon as its pins land — the settle debounce
          // exists for clicking through joined courses (#7826).
          _fitToContext(
            debounce: debounceFit && mapContext is! CoursePreviewMapContext,
          );

          // The "not enough members to start" count that dims available pins
          // (course-only; also refreshed on room sync — see the onSync handler).
          await _refreshCourseAvailableParticipants();
        } catch (e, s) {
          // Map stays usable without activity pins. The outline read reports
          // its own failures and returns a result, so what lands here is the
          // member read or a bug past the read; neither has another reporter.
          ErrorHandler.logErrorOnce(
            key:
                'world-map-course-pins:${mapContext.coursePlanId}:'
                '${e.runtimeType}',
            e: e,
            s: s,
            data: {
              'coursePlanId': mapContext.coursePlanId,
              'courseRoomId': courseRoom?.id,
            },
          );
        } finally {
          // A newer course load owns the flag; a world load sets its own.
          if (mounted && identical(_courseLoadInFlight, load)) {
            _courseLoadInFlight = null;
            setState(() => _loadingPins = false);
            viewRevision.value++;
          }
        }
        return;
      case WorldMapContext():
        _fadedMissionKey = null;
        // A course load still in flight no longer owns the loading state.
        _courseLoadInFlight = null;
        _pinsManager.resetScopedCourseOutline();
        _pinsManager.clearCourseAvailableParticipants();
        loadWorldPins();
        return;
    }
  }

  /// Resolve the viewed course's outline for a course-scoped map so the band
  /// ranks toward that course's next Mission even before the learner joins it
  /// (Will's decision). Skipped when the course is already a joined course (its
  /// outline is in the objective cache) or already resolved for this scope.
  Future<void> _ensureScopedCourseOutline(
    CourseMapContext scope,
    CourseListRules rules,
    String? courseRoomId,
  ) async {
    await _pinsManager.ensureScopedCourseOutline(
      scope,
      rules: rules,
      courseRoomId: courseRoomId,
    );
    if (mounted) _pinsChanged();
  }

  /// Rebuild for a change in which pins show (progress, the Can-Do on show,
  /// a course's outline), and tick [viewRevision]: the shell-built phone
  /// notice reads [emptyVerdict] over the same pins.
  void _pinsChanged() {
    setState(() {});
    // Not mid-load: [emptyVerdict] is held back then, and a tick would blink
    // the notice off until the load ends (see [loadWorldPins]).
    if (!_loadingPins) viewRevision.value++;
  }

  /// World pins for the current viewport, personalized to the user's language
  /// (unless widened). No-op until the camera is laid out (onMapReady retries).
  /// CEFR band, completion, and text search are applied client-side over the
  /// result via [visiblePins].
  Future<void> loadWorldPins() async {
    // The world overview draws cities and ships, never activity pins (org
    // world-view doc), so it reads none: pins are read once the view is in a
    // city, where its sessions and played activities show.
    if (!isWorld || worldOverview) return;
    final LatLngBounds bounds;
    try {
      bounds = mapController.camera.visibleBounds;
    } catch (_) {
      return; // camera not ready yet
    }

    if (mounted) setState(() => _loadingPins = true);

    try {
      _pinsDisplayLanguage =
          MatrixState.pangeaController.userController.displayLanguageCode;
      await _pinsManager.loadWorldScopedPins(
        bounds: bounds,
        // Language is fixed by the learner's settings, not a map filter, so the
        // working set is always narrowed to their L2 (world-map.instructions.md).
        l2: _filterState.filter.l2?.langCodeShort,
        // Card text (title/description/learning objective) comes back in the
        // resolved display language, canonical per card where no translation
        // row exists yet — so search matches what the learner sees (#8398).
        l1: _pinsDisplayLanguage,
      );
    } finally {
      if (mounted) {
        setState(() {
          // A course opened meanwhile is still loading its own pins.
          _loadingPins = _courseLoadInFlight != null;
          // A fresh set can add (or remove) content at the chosen level, so the
          // fallback is re-resolved against it before anything renders.
          _resolveCefrFallback();
        });
        // Fresh pins change what the narrow empty-view card should show (a
        // zoom-out can bring matches into view); loading START deliberately
        // doesn't tick — the card holds steady through a refetch instead of
        // flickering off and on.
        viewRevision.value++;
      }
    }
  }

  /// Fresh card text for the pins already shown: the camera, the loading state
  /// and the tiers' inputs are untouched.
  void _onPinsReread() {
    if (!mounted) return;
    setState(_resolveCefrFallback);
    viewRevision.value++;
  }

  /// A chat or session drawn full-screen over the map on a narrow screen; any
  /// other panel leaves the map in view.
  bool get _chatCoversMap =>
      !FluffyThemes.isColumnMode(context) &&
      parseOpenPanels(_uri).left.any((token) => token.type.isRoomPanel);

  /// Refetch the world pins when the resolved display language no longer
  /// matches the one the current set was requested with (#8398): a settings
  /// update (the "app in target language" toggle) or a language change. No-op
  /// in course scope ([loadWorldPins] guards); the next world-scoped load
  /// reads the current value regardless.
  void _refetchOnDisplayLanguageChange() {
    final displayLang =
        MatrixState.pangeaController.userController.displayLanguageCode;
    if (displayLang != _pinsDisplayLanguage) loadWorldPins();
  }

  /// Apply a filter mutation: rebuild this State (the map and the wide
  /// overlay) and tick [viewRevision] for the shell-built narrow surfaces.
  void _mutateFilter(VoidCallback mutate) {
    setState(() {
      mutate();
      _resolveCefrFallback();
    });
    viewRevision.value++;
  }

  /// Re-resolve the Level pill's fallback over the loaded set — run after every
  /// filter mutation AND after every pin load, the two things that can change
  /// whether the chosen level has content. Candidates are the renderable pins
  /// passing everything except the level term, so a fallback only ever names a
  /// level the learner can actually see (world-map.instructions.md, "Empty
  /// levels fall back to the nearest one with content").
  void _resolveCefrFallback() {
    _filterState.resolveCefrFallback(
      _pinsManager.filteredPins(
        (c) =>
            c.point != null &&
            _filterState.matchesIgnoringCefr(
              c,
              _pinsManager.displayStateOf(c),
              applyLanguage: isWorld,
            ),
      ),
    );
  }

  void setQuery(String q) => _mutateFilter(() => _filterState.setQuery(q));

  void _setL2(LanguageModel? l2) {
    _mutateFilter(() => _filterState.setL2(l2));
    loadWorldPins();
  }

  // The three map filter pills. All are client-side refinements over the loaded
  // set (level is applied client-side per the Scale boundary; party/status read
  // the pin's own facts), so each is a pure setState — no working-set re-fetch.
  void setCefrLevel(LanguageLevelTypeEnum? level) =>
      _mutateFilter(() => _filterState.setCefrLevel(level));

  void setPartySize(int? size) =>
      _mutateFilter(() => _filterState.setPartySize(size));

  void setStatus(ActivityPinState? status) =>
      _mutateFilter(() => _filterState.setStatus(status));

  void resetFilters() => _mutateFilter(() => _filterState.resetFilters());

  /// The empty card's widen lever: clear every pill to its "All …" state
  /// (level, party, status — the query and the settings-fixed language stay).
  /// ALL pills, not just level: that is what makes
  /// [MapEmptyVerdict.filtersHideMatches]'s promise true whichever pill was
  /// the excluder.
  void widenFilters() => _mutateFilter(() {
    _filterState.setCefrLevel(null);
    _filterState.setPartySize(null);
    _filterState.setStatus(null);
  });

  /// The minimal screen translation that brings [card] fully inside [safe]: zero
  /// on an axis where it already fits, otherwise just enough to clear the
  /// overflowing edge. If [card] is larger than [safe] on an axis, aligns its low
  /// edge (top/left) so the header stays visible rather than zooming (#7155).
  ///
  /// Retained as the vestigial edge-nudge geometry: the maps-like redesign routes
  /// a tap straight to focus (which glides the camera onto the pin via
  /// [_fitToContext]), so nothing calls this in-app today. Kept per design (the
  /// edge-nudge is retained but seldom needed — world-map.instructions.md).
  @visibleForTesting
  static Offset minimalShiftToFit(Rect card, Rect safe) {
    double axis(double lo, double hi, double safeLo, double safeHi) {
      if (lo < safeLo) return safeLo - lo;
      if (hi > safeHi) return safeHi - hi;
      return 0;
    }

    return Offset(
      axis(card.left, card.right, safe.left, safe.right),
      axis(card.top, card.bottom, safe.top, safe.bottom),
    );
  }

  /// Fly to a search result and focus it (the Maps-style result tap): open its
  /// detail panel, which glides the camera onto its pin via the focus fit. One
  /// step — a deliberate tap goes straight to focus, no peek. The search
  /// leaves the slot while the activity is open (#9402), taking the picked row
  /// with it, so the panel that mounts takes keyboard focus rather than
  /// dropping it to the page root (accessibility.instructions.md, "Focus after
  /// an in-place content swap").
  void flyTo(QuestActivityCard card) {
    PanelEntryIntent.instance.armForSwap();
    openActivity(card);
  }

  /// Glide back to the whole-world view. Pins and search only ever zoom the
  /// camera IN, so this is the one explicit "zoom out to everything"
  /// affordance (#7086). Camera-only: the course scope, focus, and open panels
  /// are untouched.
  ///
  /// The center is not fixed (#8121): at the zoom floor a narrow viewport
  /// shows only a slice of the world's longitudes, so a fixed (Europe-ish)
  /// center could leave every matching activity off-screen with nothing left
  /// to zoom. Center instead on the fullest viewport-sized window of the
  /// currently-matching pins ([WorldMapConstants.worldResetCenter]), falling
  /// back to the old fixed center when nothing is loaded.
  void resetToWorld() {
    _animateCameraTo(_worldResetCenter(), minZoom);
  }

  /// The reset's target center: the view showing the maximum number of the
  /// currently-matching pins (#8121) — the same [visiblePins] set the
  /// empty-view card's matches-offscreen verdict counts, so its "Zoom out"
  /// lever reveals the matches it promised.
  LatLng _worldResetCenter() {
    const fallback = LatLng(20, 0);
    final Size viewport;
    try {
      viewport = mapController.camera.nonRotatedSize;
    } catch (_) {
      return fallback; // camera not laid out yet
    }
    return WorldMapConstants.worldResetCenter(viewport, _matchPoints) ??
        fallback;
  }

  /// The viewport-derived zoom-out floor (#7813, [WorldMapConstants.minZoomFor])
  /// for the map's current size, or the safe fallback before the map has laid
  /// out (reading the camera throws until then).
  double get minZoom {
    try {
      return WorldMapConstants.minZoomFor(mapController.camera.nonRotatedSize);
    } catch (_) {
      return WorldMapConstants.fallbackMinZoom;
    }
  }

  /// Whether the camera can still zoom out (above the viewport-derived floor,
  /// #7813) — gates the empty-view card's "Zoom out?" lever on both layouts.
  /// Reading the camera throws before the map's first layout; treat that as
  /// "can zoom out", mirroring the zoom controls' default-enabled buttons.
  bool get canZoomOut {
    try {
      return WorldMapConstants.canZoomOut(mapController.camera.zoom, minZoom);
    } catch (_) {
      return true;
    }
  }

  /// Step the zoom by [delta] levels around the current center, clamped to the
  /// map's range — backs the on-map +/- buttons, since a tap/search only ever
  /// zooms IN (#7086). Accumulates toward the in-flight glide target (not the
  /// mid-glide live zoom), so rapid clicks each advance a full level instead of
  /// under-shooting, and snaps to integer levels so the steps land crisply.
  /// Rounds BEFORE clamping: the floor is fractional (#7813), and rounding a
  /// clamped value could land back below it.
  void zoomBy(double delta) {
    final base = _cameraAnimationController.isAnimating
        ? _camTargetZoom
        : mapController.camera.zoom;

    _animateCameraTo(
      mapController.camera.center,
      (base + delta).roundToDouble().clamp(minZoom, WorldMapConstants.maxZoom),
    );
  }

  /// Zoom around a point on the map by a gesture's [scale] factor — the web
  /// trackpad pinch (#8556). Direct manipulation, so it lands on the camera
  /// immediately and un-eased, exactly like the scroll wheel (see
  /// [WorldMapConstants] on why that input is deliberately not glided).
  /// [focalPoint] is the cursor's position over the map, and the spot under it
  /// holds still while the zoom changes — the same anchoring the wheel gets.
  void pinchZoom(double scale, Offset focalPoint) {
    final camera = mapController.camera;
    final zoom = WorldMapConstants.zoomAfterPinch(camera.zoom, scale, minZoom);
    // At a zoom limit the gesture has nothing left to do; moving anyway would
    // re-center on the cursor for no zoom change.
    if (zoom == camera.zoom) return;

    // Drop any glide in flight, so its next tick can't stomp the camera the
    // learner is steering by hand.
    _dropGlideInFlight();
    mapController.move(camera.focusedZoomCenter(focalPoint, zoom), zoom);
    // A pinch IS a gesture, but a controller-driven move reports itself as
    // programmatic, so raise the signal a drag or wheel gets from flutter_map
    // itself ([mapPanTick]).
    mapPanTick.value++;
  }

  /// Centers the current selection within the *exposed* canvas — the map area
  /// the left column and detail panel don't cover. A specifically-focused
  /// target centers on itself (keeping the current zoom); a course fits all
  /// its activities. Returning to World keeps the current view rather than
  /// yanking the camera. The move is an animated glide ([_animateFit]).
  ///
  /// [debounce]: when re-scoping by clicking through courses, wait until the
  /// user settles (~2s) before gliding, so the camera doesn't snap on every hop.
  /// Direct moves (a panel opening, a search-result tap) pass `false`.
  void _fitToContext({bool debounce = false}) {
    _fitDebounce?.cancel();
    if (!debounce) {
      _runFitToContext();
      return;
    }
    _fitDebounce = Timer(WorldMapConstants.fitSettleDelay, _runFitToContext);
  }

  void _runFitToContext() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        // A specific focus target PANS into the exposed canvas at the current
        // zoom — a pure glide, no zoom change in either direction (#7496: the
        // zoom-to-16 jump was disorienting). The single-point fit resolves the
        // center within the padded area; capping maxZoom at the current zoom
        // pins the zoom in place. Today that is an activity; new focus kinds
        // resolve in [_focusPoint].
        final point = _pinsManager.focusPoint(_focusForCamera);
        if (point != null) {
          _animateFit(
            CameraFit.coordinates(
              coordinates: [point],
              padding: _exposedCanvasPadding,
              maxZoom: mapController.camera.zoom,
            ),
            anchor: point,
          );
          return;
        }

        // A course PREVIEW auto-fits its activities on scope-in (#7826) — a
        // deliberate carve-out from #7616 below, for this flow only:
        // previewing IS an explicit "show me this course".
        if (MapContextController.notifier.value is CoursePreviewMapContext) {
          _fitCourseBounds();
          return;
        }

        // A joined course fades to the Mission on show's city: its ship's
        // city when the course opens, a picked Mission's city after (org
        // course-view doc, "The camera"; pangeachat/.github#780). Before
        // courses were trips no one place fit a course, so the camera stayed
        // still (#7616); the ship's city now fits. Nothing moves until the
        // Mission on show is known and has a place.
        _fadeToMissionOnShow();
      } catch (_) {
        // Controller/camera not ready yet; the next change will refit.
      }
    });
  }

  /// Inset the left/right edges by the overlays so camera targets land in the
  /// uncovered map area beside the column/panel, not behind it. The collapsed
  /// course's context bar is not part of the left overlay (#9291), so the top
  /// edge clears it instead: a course fit from the bar's own focus button
  /// would otherwise put the northernmost activities under the bar.
  EdgeInsets get _exposedCanvasPadding => EdgeInsets.fromLTRB(
    widget.leftOverlayWidth + 64.0,
    (widget.courseBarRect?.bottom ?? 0.0) + 64.0,
    widget.rightOverlayWidth + 64.0,
    widget.bottomOverlayHeight + 64.0,
  );

  /// [_exposedCanvasPadding] measured instead of estimated: the largest part
  /// of the map that nothing covers as it is drawn now ([MapCover]). For a
  /// move the learner asks for by pressing a button, which must land where
  /// they can see it whatever the panels and the phone's sheet cover at that
  /// moment. The moves the app makes by itself keep the estimate, so a sheet
  /// still sliding in, or one the learner drags, does not steer the camera.
  EdgeInsets get _openMapPadding =>
      _mapCover?.fitPadding(mapController.camera.nonRotatedSize) ??
      _exposedCanvasPadding;

  /// The focus button (#7616) — the ONE camera path that zooms. A focused
  /// activity glides in to [WorldMapConstants.focusZoom] (never zooming out
  /// past the current view); a course context zoom+pan-fits the bounds of
  /// the pins on show. Fired via [MapCameraFocusRequests] from the activity
  /// plan page and the course card header.
  void _onCameraFocusRequest() {
    if (!mounted) return;
    try {
      final point = _pinsManager.focusPoint(_focusForCamera);
      if (point != null) {
        _animateFit(
          CameraFit.coordinates(
            coordinates: [point],
            padding: _exposedCanvasPadding,
            maxZoom: mapController.camera.zoom > WorldMapConstants.focusZoom
                ? mapController.camera.zoom
                : WorldMapConstants.focusZoom,
          ),
          anchor: point,
        );
        return;
      }

      if (MapContextController.notifier.value is! CourseMapContext) return;
      // Focus on the Mission on show (the Mission card's Focus, the course
      // header's): the map fades to its city, never pans or zooms (org
      // course-view doc; pangeachat/.github#780). A preview, or a course
      // whose Mission is not known yet, fades to the pins on show.
      if (!_fadeToMissionOnShow(force: true)) {
        _fitCourseBounds(
          padding: _openMapPadding,
          onShowOnly: true,
          fade: true,
        );
      }
    } catch (_) {
      // Controller/camera not ready yet; the button can simply be pressed again.
    }
  }

  /// Fades the map to the Mission on show's city (org course-view doc,
  /// "The camera": choosing a course fades to its ship's city, picking a
  /// Mission fades to its city): the Mission's shown activities' bounds, else
  /// the city the course record names for it. Fades once per course and
  /// Mission unless [force]d (the Focus button). Returns whether there was a
  /// place to fade to; a preview, or a course whose Mission on show is not
  /// known yet, has none here.
  bool _fadeToMissionOnShow({bool force = false}) {
    final mapContext = MapContextController.notifier.value;
    if (mapContext is! CourseMapContext ||
        mapContext is CoursePreviewMapContext) {
      return false;
    }
    // Focus ([force]) goes to the Mission the card shows. Entering the
    // course goes to the Mission picked in the URL; else, on a trip, the
    // ship's stop from the record itself (no progression needed, so a course
    // in another language fades too); else the course's current Mission.
    final courseRoom = this.courseRoom;
    final copy = courseRoom?.courseMissions;
    String? mission = force ? selectedMissionId : mapContext.missionId;
    if (mission == null && copy != null) {
      final stop = CourseItinerary.shipStopOf(
        copy,
        courseRoom?.coursePosition,
        DateTime.now(),
      );
      if (stop != null) mission = copy.missions[stop].loId;
    }
    mission ??= selectedMissionId;
    if (mission == null) return false;
    final key = '${mapContext.spaceId ?? mapContext.coursePlanId}/$mission';
    if (!force && key == _fadedMissionKey) return true;
    // Focus frames the pins the map is showing, so it never lands on a place
    // with no pin on it (#10372); with none on show, all the Mission's.
    final shown = force ? _matchPoints : const <LatLng>[];
    final targets = shown.isNotEmpty
        ? shown
        : missionFadeTargets(
            pins: _pinsManager.filteredPins((_) => true),
            missionId: mission,
            recordedCity: copy?.missions
                .firstWhereOrNull((m) => m.loId == mission)
                ?.city
                ?.point,
          );
    if (targets.isEmpty) return false;
    _fadedMissionKey = key;
    _fadeFit(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(targets),
        padding: force ? _openMapPadding : _exposedCanvasPadding,
        maxZoom: WorldMapConstants.courseFitMaxZoom,
      ),
    );
    return true;
  }

  /// Where a Mission's fade lands: the placed [pins] that serve [missionId],
  /// else the [recordedCity] the course record names for it, else nowhere.
  /// Pure, so the rule is testable without a map.
  static List<LatLng> missionFadeTargets({
    required List<QuestActivityCard> pins,
    required String missionId,
    LatLng? recordedCity,
  }) {
    final points = [
      for (final card in pins)
        if (card.learningObjectiveRefs.contains(missionId)) ?card.point,
    ];
    if (points.isNotEmpty) return points;
    return [?recordedCity];
  }

  /// Fit the scoped course's activity pins into the exposed canvas — shared
  /// by the course focus button and the preview's fit-on-scope-in (#7826).
  ///
  /// The focus button ([onShowOnly]) fits the pins the map is showing
  /// ([visiblePins]): a joined course's map shows one Can-Do, and a fit over
  /// every activity in the course framed places with no pin on them, and
  /// could leave the one pin on show under a panel (#10372). When the filters
  /// leave nothing on show it fits the whole course, so the button still goes
  /// somewhere. A preview's auto-fit shows all the course's activities
  /// (course-preview.instructions.md). With [fade] the camera is set in one
  /// step under the veil ([_fadeFit]); otherwise it glides.
  void _fitCourseBounds({
    EdgeInsets? padding,
    bool onShowOnly = false,
    bool fade = false,
  }) {
    final shown = onShowOnly ? _matchPoints : const <LatLng>[];
    final points = shown.isEmpty ? _pinsManager.focusPoints : shown;
    if (points.isEmpty) return;
    final fit = CameraFit.bounds(
      bounds: LatLngBounds.fromPoints(points),
      padding: padding ?? _exposedCanvasPadding,
      maxZoom: WorldMapConstants.courseFitMaxZoom,
    );
    if (fade) {
      _fadeFit(fit);
    } else {
      _animateFit(fit);
    }
  }

  /// Fades the map to where [fit] places it (org course-view doc: a pan or
  /// zoom fetches tiles for every view it passes through and is jarring):
  /// the canvas veils, the camera is set in one step, the canvas unveils.
  void _fadeFit(CameraFit fit) {
    _dropGlideInFlight();
    mapVeiled.value = true;
    Future<void>.delayed(fadeDuration, () {
      if (!mounted) return;
      try {
        mapController.fitCamera(fit);
      } catch (_) {
        // Camera not laid out yet; the next request will land.
      }
      mapVeiled.value = false;
    });
  }

  /// Where the pins on show are ([visiblePins]): what the empty-view card's
  /// verdict counts and its remedies bring into view.
  List<LatLng> get _matchPoints =>
      visiblePins.map((c) => c.point).whereType<LatLng>().toList();

  /// Glide the camera to where [fit] would place it (instead of snapping via
  /// `fitCamera`). [CameraFit.fit] resolves the target center+zoom without
  /// moving; we tween to it. [anchor] is the pin the fit is centering (if any);
  /// it steers the pan's east/west direction so the pin stays on screen for
  /// the whole glide (#7880, [WorldMapConstants.panTargetLongitude]).
  Duration _animateFit(CameraFit fit, {LatLng? anchor}) {
    final target = fit.fit(mapController.camera);
    return _animateCameraTo(target.center, target.zoom, anchor: anchor);
  }

  /// Tween the camera center + zoom to the target. The glide length scales with
  /// the zoom distance ([WorldMapConstants.glideDurationFor]) and pan/zoom are
  /// staggered so the pan runs at the wider zoom (#7239). Re-targets cleanly if
  /// called mid-flight (the glide restarts from the current position).
  ///
  /// [anchor]: the pin being brought into view, if the move is about one. The
  /// stored target longitude is UNWRAPPED so the tween's direction carries the
  /// anchor's on-screen copy directly to its resting spot instead of taking a
  /// path that throws it off screen (#7880).
  ///
  /// A move spanning more than [WorldMapConstants.instantMoveZoomDelta] levels
  /// skips the tween and JUMPS (#7937): a tween has to render every zoom level
  /// it crosses, and the levels it passes through are exactly the ones whose
  /// tiles are not cached, so a long glide is mostly half-loaded map. Jumping
  /// fetches one level. The anchor/unwrapping machinery is moot on that path —
  /// it exists to keep a pin on screen for the duration of a flight, and there
  /// is no flight.
  /// Returns how long the camera will take to arrive — [Duration.zero] when it
  /// moved outright — so a caller that needs the destination on screen (the
  /// tutorial, before it points at a pin there) can wait exactly that long.
  Duration _animateCameraTo(LatLng center, double zoom, {LatLng? anchor}) {
    final anim = _cameraAnimationController;
    if (!mounted) {
      try {
        mapController.move(center, zoom);
      } catch (_) {}
      return Duration.zero;
    }
    if (WorldMapConstants.movesInstantly(mapController.camera.zoom, zoom)) {
      _dropGlideInFlight();
      try {
        mapController.move(center, zoom);
      } catch (_) {
        // Camera not laid out yet; the next request will land.
      }
      return Duration.zero;
    }
    final start = mapController.camera.center;
    _camStart = start;
    _camStartZoom = mapController.camera.zoom;
    _camTarget = LatLng(
      center.latitude,
      WorldMapConstants.panTargetLongitude(
        start: start.longitude,
        target: center.longitude,
        anchor: anchor?.longitude,
      ),
    );
    _camTargetZoom = zoom;
    final glide = WorldMapConstants.glideDurationFor(_camStartZoom, zoom);
    anim
      ..duration = glide
      ..reset()
      ..forward();
    return glide;
  }

  /// Abandons any glide in flight so its next tick can't stomp a camera that
  /// is about to be set directly.
  void _dropGlideInFlight() {
    _cameraAnimationController.stop();
    _camStart = null;
    _camTarget = null;
  }

  void _onCamGlideTick() {
    final start = _camStart;
    final end = _camTarget;
    if (start == null || end == null) return;

    // Stagger pan and zoom so the pan runs at the wider zoom (#7239).
    final p = WorldMapConstants.glideProgress(
      _cameraAnimationController.value,
      _camStartZoom,
      _camTargetZoom,
    );
    final lat = start.latitude + (end.latitude - start.latitude) * p.pan;
    // A plain linear tween: the direction decision (which world-copy of the
    // target to fly to, so the focused pin stays on screen) was already baked
    // into the UNWRAPPED target longitude by [_animateCameraTo] (#7880).
    // Mid-tween values may exceed +-180; `move` re-normalizes each frame.
    final lng = start.longitude + (end.longitude - start.longitude) * p.pan;
    final zoom = _camStartZoom + (_camTargetZoom - _camStartZoom) * p.zoom;
    try {
      mapController.move(LatLng(lat, lng), zoom);
    } catch (_) {
      // Camera not ready / disposed mid-tick.
    }
  }

  /// Called by the view as the camera moves. World pins re-fetch for the new
  /// viewport (debounced); course pins are context-bound. Focus is unaffected by
  /// pan/zoom — it persists until the panel closes (world-map.instructions.md).
  /// Movement-freeze tracking ([isActivelyMoving]) is driven separately by
  /// [_onMapEvent], not this callback, so it also covers a fling's coasting
  /// frames and programmatic glides (which fire `MapEventMove` without a
  /// matching `hasGesture`).
  void onMapPositionChanged(bool hasGesture) {
    // A gesture-driven move means the learner has gone back to exploring the
    // map: collapse the single-column filter surface if it is open. Fires every
    // frame of a pan, but the surface no-ops once already collapsed.
    if (hasGesture) mapPanTick.value++;
    if (!isWorld) return;
    // Crossing the city zoom swaps the world's cities and ships for the
    // city's own items, so the layers rebuild on that frame.
    final inCity = zoomedIntoCity;
    final cap = worldMaxZoom;
    if (inCity != _wasZoomedIntoCity || cap != _lastWorldMaxZoom) {
      _wasZoomedIntoCity = inCity;
      _lastWorldMaxZoom = cap;
      if (mounted) setState(() {});
    }
    _refetchDebounce?.cancel();
    _refetchDebounce = Timer(
      const Duration(milliseconds: 500),
      _onCameraSettled,
    );
  }

  /// One camera-settle pass: re-fetch the viewport's pins AND kick a (self-
  /// throttled) live-session discovery + signal recompute. Without the kick the
  /// matrix's live facts refresh only off sync ticks, so the viewport you pan
  /// to could rank against several-seconds-stale facts — the sluggish re-rank
  /// while scrolling around.
  void _onCameraSettled() {
    loadWorldPins();
    final client = _client;
    if (client != null) _discoverCoursemateSessions(client);
  }

  /// Flags [isActivelyMoving] on any camera-movement event (pan, zoom, rotate,
  /// gesture or programmatic), clearing it one settle interval after the last
  /// one — at which point the rebuild re-derives every pin/card's tier for the
  /// new camera instead of the frozen last-settled one (#7245). Applies in
  /// every map context (world and course), unlike the world-only re-fetch
  /// above.
  ///
  /// The settle also ticks [viewRevision]. The camera is an input to
  /// [emptyVerdict] ([MapEmptyVerdict.matchesOffscreen] is exactly "the
  /// matches are outside these bounds"), and the narrow surfaces are built by
  /// the shell — this State's `setState` never reaches them, so without the
  /// tick their empty-view card keeps answering for the camera it was last
  /// built at. On the world map the settle re-fetch above ticks anyway; in a
  /// course scope it doesn't run, which left the card's own Zoom out lever
  /// unable to clear the card it had just fixed (#7716).
  void _onMapEvent(MapEvent event) {
    final wasMoving = isActivelyMoving;
    _moveSettleTimer?.cancel();
    _moveSettleTimer = Timer(WorldMapConstants.moveSettle, () {
      if (!mounted) return;
      setState(() {});
      viewRevision.value++;
    });
    if (!wasMoving && mounted) setState(() {});
  }

  // ===========================================================================
  // Orientation tutorials — the greeting, then the world map itself.
  // Design: tutorials.instructions.md
  // ===========================================================================

  TutorialOverlayController get _tutorials =>
      MatrixState.tutorialOverlayController;

  /// Whether the map is currently drawing any pins at all — the signal that it
  /// has finished loading and has content, which is what the orientation
  /// sequence waits for. Deliberately not "two-role pins exist": the greeting
  /// and the map introduction point at nothing, and the pin step already has
  /// copy for the case where nothing two-role is in view.
  bool _mapIsDrawingPins = false;

  /// At most one pending check, so publishing every frame costs one callback
  /// rather than one per frame.
  bool _orientationCheckScheduled = false;

  /// The router's provider, kept so [dispose] can detach the orientation
  /// listener without reaching for an inherited widget.
  GoRouteInformationProvider? _routeProvider;

  void publishTutorialPinState({required bool hasAnyPins}) {
    _mapIsDrawingPins = hasAnyPins;
    if (!hasAnyPins) return;
    _scheduleOrientationCheck();
  }

  /// Always post-frame, and at most one pending: this is published from the
  /// view's build and fired again on every route change, and the check itself
  /// can open an overlay — which must never happen mid-frame.
  void _scheduleOrientationCheck() {
    if (_orientationCheckScheduled) return;
    _orientationCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _orientationCheckScheduled = false;
      _maybeStartOrientation();
    });
    // A post-frame callback only runs if a frame is coming; a re-ask arriving
    // between frames (pin state published from a fetch) would otherwise leave
    // the flag latched true and swallow every later re-ask.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _registerTutorialLaunchers() {
    _tutorials
      ..registerLauncher(TutorialEnum.welcome, _launchWelcomeTutorial)
      ..registerLauncher(TutorialEnum.worldMap, _launchWorldMapTutorial)
      ..registerLauncher(TutorialEnum.appTour, _launchAppTourTutorial);
  }

  void _unregisterTutorialLaunchers() {
    _tutorials
      ..unregisterLauncher(TutorialEnum.welcome, _launchWelcomeTutorial)
      ..unregisterLauncher(TutorialEnum.worldMap, _launchWorldMapTutorial)
      ..unregisterLauncher(TutorialEnum.appTour, _launchAppTourTutorial);
  }

  /// Offered only once the map is actually showing pins and nothing is covering
  /// it: an orientation step pointing at an empty, still-loading, or hidden map
  /// is worse than no orientation at all.
  void _maybeStartOrientation() {
    if (!mounted) return;

    if (!MatrixState
        .pangeaController
        .userController
        .initCompleter
        .isCompleted) {
      return;
    }

    // Not a "no" — "not yet": until the veteran backfill has evaluated, the
    // seen-flags below may be about to flip, and a welcome fired now would be
    // exactly the greeting a veteran must not get. Resolution re-asks.
    if (!TutorialSeenBackfill.instance.isResolved) return;

    // EVERY tutorial this map hosts, the tour included: leaving the tour out
    // here meant it could never fire for anyone who had finished the map
    // orientation, which is everyone it is meant for.
    final anyPending =
        _tutorials.isPending(TutorialEnum.welcome) ||
        _tutorials.isPending(TutorialEnum.worldMap) ||
        _tutorials.isPending(TutorialEnum.appTour);
    if (!anyPending) return;

    // The surface check comes FIRST, because it gates resuming as well as
    // starting: resuming onto a map that is covered or empty would relaunch a
    // step whose own surface check then dismisses it again, every frame.
    if (!_mapSurfaceIsShowing) return;

    // Already running: nothing to start, but it may have been left off screen by
    // a host teardown, a force-closed overlay, or a step whose surface went away
    // and has now come back.
    if (_tutorials.hasActiveSequence) {
      _tutorials.resumeIfStranded();
      return;
    }

    // See [appTourOutranksOrientation]: the tour beats the map introduction,
    // never the greeting.
    if (appTourOutranksOrientation(
      appTourPending: _tutorials.isPending(TutorialEnum.appTour),
      welcomePending: _tutorials.isPending(TutorialEnum.welcome),
      hasFinishedAnActivity: _hasFinishedAnActivity,
    )) {
      _tutorials.requestSequence(TutorialSequences.appTourSequence);
      return;
    }

    _tutorials.requestSequence(TutorialSequences.worldOrientationSequence);
  }

  /// The app tour's gate: the learner has finished at least one activity.
  /// A standing "ever finished one" flag — safe for existing accounts because
  /// the veteran backfill marks their tour seen before triggers run, and
  /// [appTourOutranksOrientation] greets anyone unseen-welcome first.
  bool get _hasFinishedAnActivity =>
      _client?.hasAnyFinishedActivitySession == true;

  /// The activity the world tutorial's second step points at, chosen once when
  /// that step launches. See [pickStarterActivity].
  QuestActivityCard? _tutorialStarterActivity;

  /// The chosen activity's id, so the view can keep its pin at a weight the
  /// learner can actually see. Null whenever the tutorial is not pointing at
  /// one.
  String? get tutorialStarterActivityId =>
      _tutorials.isCurrentTutorial(TutorialEnum.worldMap)
      ? _tutorialStarterActivity?.activityId
      : null;

  Iterable<PanelTypesEnum> get _openLeftPanelTypes =>
      parseOpenPanels(_uri).left.map((token) => token.type);

  bool _hasActivityPanelOpen() {
    if (!mounted) return false;
    return _openLeftPanelTypes.contains(PanelTypesEnum.activity);
  }

  /// The chosen pin's rect on screen, published by the view each frame — it is
  /// the only place that knows the tier the pin actually drew at, and a hole
  /// sized for the wrong tier lands nowhere near the pin.
  Rect? _tutorialStarterRect;

  void publishTutorialPinRect(Rect? rect) => _tutorialStarterRect = rect;

  /// Bring the chosen activity to the middle of the map, and wait for it to get
  /// there. Deliberately NOT the focus token: focus is the learner's own "I'm
  /// working with this one" state, with its own ring, and the tutorial has chosen
  /// nothing on their behalf — it is only pointing. Reuses the same fit + glide
  /// the focus request does.
  ///
  /// Awaited by the step BEFORE the one that points at the pin, so the pin is on
  /// screen — and has a rect — by the time that step asks where it is.
  Future<void> _centerOnTutorialStarter() async {
    final point = _tutorialStarterActivity?.point;
    if (point == null) return;
    final glide = _animateFit(
      CameraFit.coordinates(
        coordinates: [point],
        padding: _exposedCanvasPadding,
        maxZoom: WorldMapConstants.focusZoom,
      ),
      anchor: point,
    );
    await Future.delayed(glide + TutorialConstants.stepSettleDelay);
  }

  Uri get _uri => GoRouter.of(context).routeInformationProvider.value.uri;

  /// Whether a right-column analytics panel is open — the gate for the tour's
  /// analytics step.
  bool get _hasAnalyticsPanelOpen => parseOpenPanels(
    _uri,
  ).right.any((token) => token.type.isNonPracticeAnalyticsPanel);

  /// Navigates the tour to [location], then holds
  /// [TutorialConstants.stepSettleDelay] so the learner sees what opened before
  /// the next message arrives over it. Every tour step that moves does this, so
  /// the beat is uniform and lives in one place.
  Future<void> _goAndSettle(String location) async {
    context.go(location);
    await Future.delayed(TutorialConstants.stepSettleDelay);
  }

  /// Where the tour's Courses step goes: the Courses list, or, while it is
  /// hidden for a managed student, the course the step points at.
  String _tourCoursesStepUri() {
    final course = _client?.coursesTourCourse(L10n.of(context));
    return course == null
        ? WorkspaceNav.openAddCourse(_uri)
        : WorkspaceNav.openCourseSection(_uri, course.id, keepRoom: false);
  }

  /// Each step opens the panel it is describing exactly as the learner would —
  /// through the workspace URL, never by reaching into panel state, because the
  /// URL is the single source of truth for which panels are open
  /// (routing.instructions.md) — then gates its own advance on that panel
  /// actually being open.
  Future<void> _launchAppTourTutorial() async {
    if (!mounted) return;
    final joinedCourses = _client?.joinedCourseRooms.length ?? 0;

    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.appTour,
        stepsData: [
          // The offer. Nothing lit, and a tap outside the two buttons does
          // nothing (see TutorialStepStyle.choices). Accepting clears every
          // open surface back to the bare map: the offer can fire over
          // single-column surfaces that hide the nav rail (the activity plan
          // sheet), and the next step points at a rail item. Only on accept —
          // a decline routes to skip and never runs this, so saying no costs
          // the learner nothing they had open.
          TutorialStepData(
            canShowNextStep: () => true,
            onTap: () => _goAndSettle(WorkspaceNav.clearAll()),
          ),
          TutorialStepData.single(
            targetKey: TutorialTargetIds.navChats,
            onTap: () => _goAndSettle(
              WorkspaceNav.setSection(
                _uri,
                const ChatsPanelToken(),
                keepRoom: false,
              ),
            ),
            canShowNextStep: () => parseOpenPanels(
              _uri,
            ).left.any((token) => token.type.isLeftChatList),
          ),
          TutorialStepData.single(
            targetKey: TutorialTargetIds.navCourses,
            onTap: () => _goAndSettle(_tourCoursesStepUri()),
            // A managed student with the list hidden and no course has
            // nothing here to point at, and the copy offers what they cannot
            // do (managed-accounts.instructions.md).
            skip: () => _client?.skipsCoursesTourStep == true,
            canShowNextStep: () => parseOpenPanels(
              _uri,
            ).left.any((token) => token.type.isCourseRelated),
            tooltipArgs: () => joinedCourses > 0 ? const ['some'] : const [],
          ),
          TutorialStepData.single(
            targetKey: TutorialTargetIds.analyticsVocabTracker,
            onTap: () => _goAndSettle(WorkspaceNav.openAnalytics(_uri)),
            canShowNextStep: () => _hasAnalyticsPanelOpen,
          ),
          TutorialStepData.single(
            targetKey: TutorialTargetIds.analyticsPracticeButton(
              ConstructTypeEnum.vocab.name,
            ),
            // Deliberately does NOT open practice, and does NOT gate on it:
            // the button is disabled below ten collected words, which is
            // exactly where a learner is right after their first activity. The
            // step shows them where practice lives; gating on it opening would
            // stall the tour for the learner it is for.
            // Leaving, it clears back to the bare map: on single-column the
            // analytics panel covers the nav rail the next step points at.
            // _goAndSettle holds the same beat the bare delay here did.
            onTap: () => _goAndSettle(WorkspaceNav.clearAll()),
            canShowNextStep: () => true,
          ),
          TutorialStepData.single(
            targetKey: TutorialTargetIds.navWorld,
            onTap: () => _goAndSettle(WorkspaceNav.clearAll()),
            canShowNextStep: () => true,
          ),
        ],
      ),
      isFocused: true,
    );
  }

  /// This map's live answer to [orientationSurfaceGate], which owns the rule.
  bool get _mapSurfaceIsShowing {
    final panels = parseOpenPanels(_uri);
    return orientationSurfaceGate(
      isWorldScope: isWorld,
      mapIsDrawingPins: _mapIsDrawingPins,
      hasRightPanel: panels.right.isNotEmpty,
      leftPanels: panels.left.map((token) => token.type),
      isSingleColumn: !FluffyThemes.isColumnMode(context),
    );
  }

  Future<void> _launchWelcomeTutorial() async {
    if (!mounted) return;
    final greeting = await TutorialCopy.targetLanguageGreeting(context);
    if (!mounted) return;
    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel.welcome(greeting),
      isFocused: true,
    );
  }

  Future<void> _launchWorldMapTutorial() async {
    if (!mounted) return;

    // The first step is about the whole screen, so it clears the screen: every
    // left and right panel closes and the learner lands on the bare map, which
    // is the app's home surface on every platform — so nothing is stranded.
    // Only on the FIRST step: a resume onto the pin step must not shut a panel
    // the learner opened themselves.
    if (_tutorials.state.model.stepIndex == 0) {
      context.go(WorkspaceNav.clearAll());
    }

    // Chosen ONCE per launch and held, because the pin set is reloaded on every
    // camera settle: re-picking per frame would swap the activity out from under
    // the learner mid-sentence.
    final starter = pickStarterActivity(
      candidates: visiblePins,
      stateOf: displayStateOf,
    );
    // Nothing on the map the learner could actually start. Don't launch — the
    // host re-asks on the next pin publish, so this heals itself once the map
    // has a two-role activity instead of showing a step with nothing in it.
    if (starter == null) return;
    _tutorialStarterActivity = starter;

    final l2 = MatrixState.pangeaController.userController.userL2;
    final languageName = l2?.getDisplayName(L10n.of(context)) ?? '';

    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.worldMap,
        stepsData: [
          // No spotlight: lighting the whole map punches the entire scrim out,
          // which reads as the tutorial having closed. This step is about the
          // map as a whole, so its template withholds the scrim instead and
          // seats the card at the bottom of the screen
          // ([TutorialStepTemplates.worldMap]).
          TutorialStepData(
            canShowNextStep: () => true,
            tooltipArgs: () => [languageName],
            // The camera moves on the way OUT of this step, not into it: this
            // step is about the map as the learner already has it, and the next
            // one is what the chosen activity is for. Awaited, so the pin has
            // arrived — and has a rect — before that step asks where it is.
            onTap: _centerOnTutorialStarter,
          ),
          TutorialStepData(
            // The one chosen pin, projected through the live camera so the hole
            // tracks it while the map glides to centre it. Pins carry no target
            // ids — a repeating world mounts each one several times — which is
            // what [TutorialStepData.spotlightRects] exists for.
            spotlightRects: () {
              final rect = _tutorialStarterRect;
              return rect == null ? const <Rect>[] : [rect];
            },
            // A tap ANYWHERE opens the chosen activity. The learner cannot miss
            // it and cannot pick the wrong one, which is the whole reason this
            // step points at one activity instead of highlighting many.
            onTap: () async => openActivity(starter),
            canShowNextStep: _hasActivityPanelOpen,
            // The card belongs over the map; nothing else here would say so.
            surfaceIsVisible: () => _mapSurfaceIsShowing,
          ),
        ],
      ),
      isFocused: true,
    );
  }

  /// Open the activity detail in-place, preserving the current route (map stays
  /// put) as a `left=activity:` panel token, which also focuses the pin. The
  /// panel fetches the full plan on open. This is the one-step tap target: any
  /// pin tap (dot / card) and a search-result tap route here (no peek).
  void openActivity(QuestActivityCard card) {
    // Pins are inert while PREVIEWING a course (#7826): they still promote and
    // demote through the ranked tiers, but opening a plan would navigate away
    // from the join decision. Guards every tap funnel.
    if (MapContextController.notifier.value is CoursePreviewMapContext) return;
    final uri = GoRouter.of(context).routeInformationProvider.value.uri;
    // A discussion opens from the learner's standing in the course on show
    // only, since rooms are per course; with no seat there, its start page
    // and Join. Never another course's room, or a room an admin was joined
    // to without a seat.
    if (card.activityMode.opensSharedRoom) {
      final own = client
          ?.discussionStandingFor(card.activityId, courseId: courseRoom?.id)
          .room;
      context.go(
        own != null
            ? WorkspaceNav.openRoomById(uri, own.id)
            : WorkspaceNav.openActivity(uri, card.activityId),
      );
      return;
    }
    // Seat the activity as the sole left token via the nav helper — no raw
    // query surgery in feature code (routing.instructions.md). The course
    // context is kept: a pin on a course-scoped map closes back to the course,
    // a pin on the world map has none and closes with an X. A held session
    // resumes via the token's session-binding field (#7257). The map focuses
    // the activity's pin via the token (`mapFocusFor` → `ActivityFocus`).
    final myRoom = client?.activeActivityInstance(card.activityId);
    context.go(
      WorkspaceNav.openActivity(uri, card.activityId, roomId: myRoom?.id),
    );
  }

  /// The large card's X (#7207): demote this activity out of the large tier
  /// for [WorldMapDismissals.ttl] — it re-renders at whatever lighter tier it
  /// earns (mid where eligible, else a dot), never disappearing from the map,
  /// and returns to large contention when the TTL lapses (#7245). If the
  /// dismissed card is the focused one, the X also clears focus (drops the
  /// activity panel token, same as the panel's own close) so an open panel never
  /// points at a non-large pin.
  void dismissLargeCard(QuestActivityCard card) {
    setState(() => _dismissals.dismiss(card.activityId, DateTime.now()));
    _armDismissalExpiryTimer();
    if (focusedActivityId == card.activityId) {
      final uri = GoRouter.of(context).routeInformationProvider.value.uri;
      context.go(WorkspaceNav.dropActivityOverlay(uri));
    }
  }

  /// Re-rank when the earliest dismissal lapses; re-armed then for the next
  /// one, so each expiry surfaces its card even on an idle map.
  void _armDismissalExpiryTimer() {
    _dismissalExpiryTimer?.cancel();
    final expiry = _dismissals.nextExpiry(DateTime.now());
    if (expiry == null) return;
    _dismissalExpiryTimer = Timer(expiry.difference(DateTime.now()), () {
      if (mounted) setState(() {});
      _armDismissalExpiryTimer();
    });
  }

  @override
  Widget build(BuildContext context) => WorldMapView(this);
}
