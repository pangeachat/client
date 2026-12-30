import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:collection/collection.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:latlong2/latlong.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shimmer/shimmer.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/connection_status/filtered_network_controller.dart';
import 'package:fluffychat/features/connection_status/network_host_category.dart';
import 'package:fluffychat/features/connection_status/widgets/filtered_network_note.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/room_summaries/room_summaries_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/map_tiles.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/world/course_preview_banner.dart';
import 'package:fluffychat/routes/world/dot_markers_layer.dart';
import 'package:fluffychat/routes/world/exiting_large_markers_layer.dart';
import 'package:fluffychat/routes/world/exiting_markers_layer.dart';
import 'package:fluffychat/routes/world/large_markers_layer.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/map_credits.dart';
import 'package:fluffychat/routes/world/map_exit_tracker.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/routes/world/map_view_wrap.dart';
import 'package:fluffychat/routes/world/panel_card.dart';
import 'package:fluffychat/routes/world/pin_semantics_layer.dart';
import 'package:fluffychat/routes/world/stamp_word_web.dart';
import 'package:fluffychat/routes/world/tile_http_client.dart';
import 'package:fluffychat/routes/world/tile_retry_queue.dart';
import 'package:fluffychat/routes/world/trackpad_pinch_zoom.dart';
import 'package:fluffychat/routes/world/world_analytics_bar.dart';
import 'package:fluffychat/routes/world/world_map.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/routes/world/world_map_constants.dart';
import 'package:fluffychat/routes/world/world_map_empty_view_card.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';
import 'package:fluffychat/routes/world/world_map_large_card.dart';
import 'package:fluffychat/routes/world/world_map_pin_budget.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/routes/world/world_map_room_extension.dart';
import 'package:fluffychat/routes/world/world_map_search_overlay.dart';
import 'package:fluffychat/routes/world/world_view_cards.dart';
import 'package:fluffychat/routes/world/world_view_markers.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The per-frame pin draw model resolved by [_WorldMapViewState._resolvePinRender]:
/// the visible set and, for each *rendered* pin id, its tier / colour-state /
/// pinged-badge / star tier. Only the pins the width-driven budget admits (the
/// `N` the ranking picks, plus the reserved trail) get a tier here; the rest
/// are not drawn (no clustering — world-map.instructions.md). Lets the build
/// method read as composition (resolve the model, then lay out the marker
/// layers).
class _PinRenderer {
  final List<QuestActivityCard> visible;
  final Map<String, ActivityStarLevel> activityIdToStarLevel;
  final Map<String, ActivityPinState> activityIdToState;
  final Map<String, bool> activityIdToPingStatus;

  /// Tier per rendered pin. A pin with no entry here fell outside the budget cap
  /// `N` this view and is not drawn (there is no cluster bubble to collapse into).
  final Map<String, PinTier> activityIdToTier;

  /// The ranking's order of the drawn pins ([RankingResult.ordered]).
  final List<String> rankedIds;

  /// The id of the focused activity (its detail panel is open), or null. The
  /// pin/card carrying this id draws a distinct focus ring at whatever tier it
  /// sits — persistent through zoom/pan, cleared when the panel closes or
  /// another activity is focused (#7349). See world-map.instructions.md.
  final String? focusedId;

  /// Ids of `available` pins the learner can't start yet — their role count
  /// exceeds the course's available members (course-scoped map only). These
  /// pins and their labels render at half opacity. Never holds joinable /
  /// ongoing / inProgress ids, and is empty on the world map.
  final Set<String> nonStartableIds;

  const _PinRenderer({
    required this.visible,
    required this.activityIdToStarLevel,
    required this.activityIdToState,
    required this.activityIdToPingStatus,
    required this.activityIdToTier,
    required this.rankedIds,
    required this.focusedId,
    this.nonStartableIds = const {},
  });

  List<QuestActivityCard> get largeCards => visible
      .where(
        (c) =>
            c.point != null && activityIdToTier[c.activityId] == PinTier.large,
      )
      .toList();

  /// The rendered mid + small pins (large cards render above). A pin with no tier
  /// assignment (beyond the budget cap `N`) is excluded — it is simply not drawn.
  List<QuestActivityCard> get nonLargeCards => visible.where((c) {
    if (c.point == null) return false;
    final tier = activityIdToTier[c.activityId];
    return tier == PinTier.mid || tier == PinTier.small;
  }).toList();

  /// Every rendered pin in keyboard and screen-reader order: cards, mid pins,
  /// then dots ([keyboardPinOrder]).
  List<QuestActivityCard> get keyboardOrder => keyboardPinOrder(
    drawn: [...largeCards, ...nonLargeCards],
    tierOf: activityIdToTier,
    rankedIds: rankedIds,
  );

  // Whether a rendered pin wears the completed stamp (world-map.instructions.md,
  // "Goal Progress").
  ActivityStarLevel starLevelOf(String id) =>
      activityIdToStarLevel[id] ?? ActivityStarLevel.none;

  ActivityPinState stateOf(String id) =>
      activityIdToState[id] ?? ActivityPinState.available;

  /// True when [id] is an `available` pin the learner can't start yet — its
  /// pin and label render at half opacity (course-scoped map only).
  bool nonStartableOf(String id) => nonStartableIds.contains(id);

  bool pingedOf(String id) => activityIdToPingStatus[id] ?? false;

  PinTier tierOf(String id) => activityIdToTier[id] ?? PinTier.small;
}

/// Cached render snapshot for a pin that is animating out of the active set.
class PinSnapshot {
  final QuestActivityCard card;
  final ActivityPinState state;
  final PinTier tier;
  final bool pinged;
  final ActivityStarLevel starLevel;

  const PinSnapshot({
    required this.card,
    required this.state,
    required this.tier,
    required this.pinged,
    required this.starLevel,
  });
}

/// Cached render snapshot for a large card that is animating out (demoted, or
/// simply no longer fits) — everything [WorldMapLargeCard] needs, frozen at
/// its last live frame so it renders identically while it shrinks away.
class LargeCardSnapshot {
  final QuestActivityCard card;
  final ActivityPinState state;
  final bool pinged;
  final ActivityPlanModel? plan;
  final Room? liveRoom;

  /// The learner's total XP from this activity, for a played card's coin.
  final int xpEarned;
  final List<String> participants;
  final int openSlots;

  /// How many open sessions a joinable card offers, for its "Open (N)".
  final int openSessions;

  /// The session level the card names, or null ([PlayLevel.shownOnCard]).
  final PlayLevel? playLevel;
  final ActivityStarLevel starLevel;

  /// True when this is an `available` card the course can't currently staff
  /// (its role count outruns the available members) — the card renders at 50%
  /// opacity, the large-tier mirror of an understaffed mid pin
  /// (world-map.instructions.md, "Understaffed pins"). Course-scoped only; never
  /// set on the world map or for a live/completed card.
  final bool understaffed;

  /// The card shows its original text while the translation is on its way
  /// ([WorldMapPinsManager.isTranslating]).
  final bool translating;

  const LargeCardSnapshot({
    required this.card,
    required this.state,
    required this.pinged,
    required this.plan,
    required this.liveRoom,
    required this.xpEarned,
    required this.participants,
    required this.openSlots,
    this.openSessions = 0,
    this.playLevel,
    required this.starLevel,
    this.understaffed = false,
    this.translating = false,
  });
}

/// The render of the persistent world map, driven by its [WorldMapController].
/// It reads the controller's cached signals / stars / pins / progression, applies
/// the per-frame single-score relevance ranking capped by the width-driven pin
/// budget to pick each pin's tier (small dot / mid pin / large featured card),
/// and lays the pins, basemap tiles, and (World only) the search-filter overlay
/// over the map. Small dots render individually — no clustering. All interaction
/// routes back to the controller (tap any pin → open/focus the activity, filter →
/// reload). No pin is ever locked (#7186). See world-map.instructions.md.
class WorldMapView extends StatefulWidget {
  final WorldMapController controller;

  const WorldMapView(this.controller, {super.key});

  /// Whether an open activity takes the world search out of the wide map's
  /// top-left slot: one does while its plan or its session chat is open, which
  /// is what [WorldMapController.focusedActivityId] resolves. The learner is
  /// working with that activity, and the search's pills read as settings for
  /// it (world-map.instructions.md, "An open activity hides the search").
  /// The query and pills stay set on the map, so the search comes back as it
  /// was when the activity closes. Pure so the rule is unit-testable without
  /// pumping the map.
  @visibleForTesting
  static bool activityHidesSearch(String? focusedActivityId) =>
      focusedActivityId != null;

  /// The gap a card or mid pin keeps from the screen's edges and the side
  /// overlays ([pinSafeArea]).
  static const double pinSafeAreaMargin = 12.0;

  /// Where a card or mid pin may sit, in the map's coordinates: a map of
  /// [mapSize] inside the device's safe area ([padding]) and the left and
  /// right overlays (the open panels, which the shell measures from inside
  /// that safe area), inset by [pinSafeAreaMargin].
  static Rect pinSafeArea({
    required Size mapSize,
    required EdgeInsets padding,
    required double leftOverlayWidth,
    required double rightOverlayWidth,
  }) => Rect.fromLTRB(
    padding.left + leftOverlayWidth,
    padding.top,
    mapSize.width - padding.right - rightOverlayWidth,
    mapSize.height - padding.bottom,
  ).deflate(pinSafeAreaMargin);

  @override
  State<WorldMapView> createState() => _WorldMapViewState();
}

class _WorldMapViewState extends State<WorldMapView>
    with WidgetsBindingObserver {
  /// flutter_map's keyboard focus node, owned here so it can skip Tab
  /// traversal (#7219): the map's focus target is invisible, so a Tab stop on
  /// it reads as "nothing selected". Clicking the map still focuses it for
  /// keyboard panning. flutter_map only disposes the node when it created it
  /// itself, so an injected one is disposed here.
  final FocusNode _mapKeyboardFocusNode = FocusNode(
    debugLabel: 'FlutterMap',
    skipTraversal: true,
  );

  /// Native requests carry the Stadia API key ([MapTiles.headers]) and a
  /// User-Agent naming the app with a contact URL. Web can set neither (a
  /// browser limitation flutter_map documents on `TileProvider.headers`);
  /// Stadia authenticates web by the page's domain instead.
  ///
  /// One provider instance for the State's lifetime: `TileLayer` disposes its
  /// final widget's provider, but never intermediate ones, so constructing a
  /// fresh provider each build would leak its HTTP client.
  ///
  /// The client is ours, not flutter_map's internal one, so that a native
  /// connection drop surfaces as an error tile instead of a silent
  /// transparent success (#8844) — see [TileHttpClient]. flutter_map only
  /// closes a client it created itself; this one is closed in [dispose].
  final TileHttpClient _tileHttpClient = TileHttpClient();

  late final NetworkTileProvider _tileProvider = NetworkTileProvider(
    headers: {
      ...MapTiles.headers,
      if (!kIsWeb)
        'User-Agent':
            'flutter_map (com.talktolearn.chat; +${AppConfig.website})',
    },
    httpClient: _tileHttpClient,
    // A blocking provider tends to answer with an error status whose body is
    // itself a decodable "blocked" image; flutter_map's default decodes and
    // DISPLAYS it, hiding the block from `errorTileCallback`. Treat any
    // non-2xx as a hard error instead, so telemetry fires and the tile
    // degrades to the map background. What this still cannot catch is a wrong
    // image served with HTTP 200 (#8585's mode) — see
    // world-map-tiles.instructions.md.
    attemptDecodeOfHttpErrorResponses: false,
  );

  /// Tile-failure telemetry (#8603), split by what the failure means:
  ///
  /// - The tile server ANSWERED with a non-2xx ([NetworkImageLoadException],
  ///   which is all a non-2xx can surface as under
  ///   `attemptDecodeOfHttpErrorResponses: false`) — the provider-blocking
  ///   signature this issue exists to detect. Escalates through
  ///   [ErrorHandler.logErrorOnce], one report per app session: enough to see
  ///   a block spike across sessions in Sentry (and alert on it later), never
  ///   event spam. Explicit warning level — a tile block degrades the map, it
  ///   doesn't break the app.
  /// - Anything else ([TileConnectionException] from [_tileHttpClient]:
  ///   socket errors, timeouts, connection drops) is the user's own
  ///   connectivity — a rate-limited breadcrumb only, context on whatever
  ///   event reports next. An offline learner must not generate events. The
  ///   tile is queued on [_tileRetries] so it fills in once the network is
  ///   back (#8844).
  ///
  /// Every failure, either class, leaves the breadcrumb. What neither class
  /// covers is a wrong image served with HTTP 200 (#8585's mode) — see
  /// world-map-tiles.instructions.md.
  DateTime? _lastTileErrorCrumb;

  /// Tiles that failed on connectivity, retried in place once it returns
  /// (#8844). App resume is the moment the network is most likely back — the
  /// learner toggled airplane mode, or reopened the app somewhere with signal
  /// — so it retries immediately instead of waiting out the backoff.
  final TileRetryQueue _tileRetries = TileRetryQueue();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tileRetries.retryNow();
  }

  void _onTileError(TileImage tile, Object error, StackTrace? stackTrace) {
    final now = DateTime.now();
    if (_lastTileErrorCrumb == null ||
        now.difference(_lastTileErrorCrumb!) >= const Duration(seconds: 30)) {
      _lastTileErrorCrumb = now;
      Sentry.addBreadcrumb(
        Breadcrumb(
          category: 'world_map.tile_error',
          message: error.toString(),
          data: {'tile': tile.coordinates.toString()},
          level: SentryLevel.warning,
        ),
      );
    }

    if (error is NetworkImageLoadException) {
      ErrorHandler.logErrorOnce(
        key: 'world_map.tile_http_error',
        e: error,
        s: stackTrace,
        data: {
          'tile': tile.coordinates.toString(),
          'statusCode': error.statusCode,
        },
        level: SentryLevel.warning,
      );
      return;
    }
    _tileRetries.schedule(tile);
    // A connectivity failure is the learner's own network — offline, or a
    // filter. The check tells which, and reports only a filter.
    unawaited(
      FilteredNetworkController.instance.checkIfStale(NetworkHostCategory.map),
    );
  }

  /// Entry/exit animation bookkeeping for the small/mid dot tier: which pins
  /// are shrinking out, and which have already played their pop-in. See
  /// [MapExitTracker] for why only an on-screen pin ever animates out (#8155).
  final MapExitTracker<PinSnapshot> _dotExits = MapExitTracker();

  /// Mirrors [_dotExits] for the large tier ([WorldMapLargeCardAnimated]): a
  /// card demoted out of the tier (X-dismissed, out-ranked, or no longer fits)
  /// shrinks away instead of vanishing instantly, while its dot (mid where
  /// eligible, else small) pops in fresh the same frame.
  final MapExitTracker<LargeCardSnapshot> _largeExits = MapExitTracker();

  /// The last render model computed while the camera was settled. Reused
  /// as-is while [WorldMapController.isActivelyMoving] is true, instead of
  /// recomputing tiers/placement against the live, still-moving camera —
  /// every pin/card holds its tier and size through a pan/zoom gesture and
  /// only actually resizes/dismisses once movement is confirmed settled
  /// (#7245).
  _PinRenderer? _lastSettledRenderer;

  /// The world view's open card, if any, with the point it stands on.
  ({LatLng point, Widget card})? _worldCard(BuildContext context) {
    final controller = widget.controller;
    final uri = GoRouterState.of(context).uri;
    if (controller.selectedWorldCity case final city?) {
      return (
        point: city.point,
        card: WorldCityCard(
          key: ValueKey('city-card:${city.key}'),
          city: city,
          activityIds: controller.activityIdsAt(city),
          onExplore: () => controller.fadeToCity(city),
          onOpenActivity: (id) =>
              context.go(WorkspaceNav.openActivity(uri, id)),
          onDismiss: controller.dismissWorldCard,
        ),
      );
    }
    if (controller.selectedWorldShip case final ship?) {
      return (
        point: ship.point,
        card: WorldShipCard(
          key: ValueKey('ship-card:${ship.roomId}'),
          info: controller.shipInfo(ship),
          onOpen: () => context.go(
            ship.aboard
                ? WorkspaceNav.openCourseSection(
                    uri,
                    ship.roomId,
                    keepRoom: false,
                  )
                : WorkspaceNav.openCoursePreview(uri, ship.roomId),
          ),
          onDismiss: controller.dismissWorldCard,
        ),
      );
    }
    return null;
  }

  /// The marker box for a pin — [PinTier.markerBox]: the tier size for a
  /// teardrop or card, and the min touch-target square for a dot-shaped pin (a
  /// small dot or the trail star), which also holds the largest star (#7688).
  static Size _markerBox(ActivityPinState state, PinTier tier) =>
      tier.markerBox(state);

  /// The marker's anchor within its box — where [Marker.point] (the geographic
  /// coordinate) lands on screen. A mid pin is a teardrop whose pointed tip is
  /// the true location marker, so the anchor must sit at that tip (the bottom-
  /// centre of the box — the count now stacks inside the head, so there's no
  /// reserved label row and the tip is the box's lowest point), not the box's
  /// vertical centre (flutter_map's default `Alignment.center`) — otherwise the
  /// pin would float off its true location.
  ///
  /// flutter_map's `alignment` is inverted from intuition — `Alignment.topCenter`
  /// puts the marker *above* the point (so the point lands at the box's bottom).
  /// [Marker.computePixelAlignment] does that sign for us from the tip's pixel
  /// offset down the box. Every other case (small dot, inProgress star) is a
  /// plain box with no point, so the default centre anchor is already correct.
  static Alignment _markerAlignment(ActivityPinState state, PinTier tier) {
    if (tier != PinTier.mid || state == ActivityPinState.inProgress) {
      return Alignment.center;
    }
    // The teardrop's tip (its geographic anchor) is the box's lowest point —
    // the head + point stack, with no reserved label row below it.
    final tipY = PinSize.midDiameter + PinSize.midPointHeight;
    return Marker.computePixelAlignment(
      width: PinSize.midDiameter,
      height: tipY,
      left: PinSize.midDiameter / 2,
      top: tipY,
    );
  }

  /// Hand the tutorial the on-screen rect of the pin it is pointing at, so its
  /// spotlight can be a hole the size and shape of that pin.
  ///
  /// It has to come from here: only this method knows which TIER the pin drew at
  /// this frame, and each tier anchors its box to the geographic point
  /// differently ([pinRectAt]). Sized for the wrong tier the hole lands off the
  /// pin entirely — a mid-sized circle over a large card sits below its tail.
  /// Projected from the live camera, so the hole tracks the pin while the map
  /// glides it to the middle.
  void _publishTutorialPinRect({
    required String? id,
    required PinTier? tier,
    required ActivityPinState? state,
    required LatLng? point,
  }) {
    final box = MatrixState.pAnyState.getRenderBox(
      TutorialTargetIds.worldMapViewport,
    );
    if (id == null ||
        point == null ||
        tier == null ||
        state == null ||
        box == null) {
      widget.controller.publishTutorialPinRect(null);
      return;
    }
    try {
      final local = pinRectAt(
        widget.controller.mapController.camera.wrappedScreenOffset(point),
        tier: tier,
        state: state,
        largeTailHeight: WorldMapLargeCard.tailHeight,
        largeBadgeOverhang: WorldMapLargeCard.badgeOverhang,
      );
      widget.controller.publishTutorialPinRect(
        local.shift(box.localToGlobal(Offset.zero)),
      );
    } catch (_) {
      // Camera not laid out yet; the next frame publishes it.
      widget.controller.publishTutorialPinRect(null);
    }
  }

  /// Whether [point] currently falls inside the camera's visible bounds — the
  /// gate on queueing (and keeping) an exit animation, since flutter_map's
  /// MarkerLayer only builds markers it doesn't cull. Null point, or a camera
  /// that isn't laid out yet, counts as on screen so nothing is dropped before
  /// the map can answer.
  bool _isOnScreen(LatLng? point) {
    if (point == null) return true;
    try {
      return widget.controller.mapController.camera.visibleBounds
          .containsWrapped(point);
    } catch (_) {
      return true;
    }
  }

  /// Hands this frame's non-large pins to [_dotExits], which detects the ones
  /// newly gone and starts their shrink-out from their last-known render state
  /// — **including** a pin promoted to large: its dot shrinks away in this layer
  /// while [WorldMapLargeCardAnimated] grows the new card in at the same spot
  /// ([_largeMarkers]), so promotion reads as one pin morphing into a card
  /// rather than an instant swap. A pin the camera merely panned away from is
  /// dropped instead of animated (#8155 — see [MapExitTracker]). Called at the
  /// top of [build] before the marker layers are constructed — mutates the
  /// trackers without calling setState.
  void _updateExiting(_PinRenderer render) {
    _dotExits.update(
      active: {
        for (final card in render.nonLargeCards)
          card.activityId: PinSnapshot(
            card: card,
            state: render.stateOf(card.activityId),
            tier: render.tierOf(card.activityId),
            pinged: render.pingedOf(card.activityId),
            starLevel: render.starLevelOf(card.activityId),
          ),
      },
      isOnScreen: (snapshot) => _isOnScreen(snapshot.card.point),
    );
  }

  /// Mirrors [_updateExiting] for the large tier, over the cards resolved for
  /// this frame.
  void _updateExitingLarge(Map<String, LargeCardSnapshot> currentLarge) {
    _largeExits.update(
      active: currentLarge,
      isOnScreen: (snapshot) => _isOnScreen(snapshot.card.point),
    );
  }

  /// Resolve the per-frame pin draw model: the width-driven budget, the ranked +
  /// trail-reserved candidate list capped to `N`, and each rendered pin's tier /
  /// colour-state / pinged / star tier. Rebuilt each frame from the controller's cached
  /// signals + progression so a star award or a panel opening re-ranks next build.
  /// See world-map.instructions.md ("Priority matrix").
  _PinRenderer _resolvePinRender(BuildContext context) {
    // While the camera is actively moving, hold the last-settled render model
    // instead of recomputing against the live, still-moving camera bounds —
    // freezes every pin/card's tier and size for the gesture's duration
    // (#7245). The same freeze also holds through the L1 shimmer window, so pins
    // keep their pre-change tiers instead of re-tiering against reset signals.
    // Falls through to a fresh compute if nothing has settled yet (e.g. the very
    // first frame).
    final cached = _lastSettledRenderer;
    if ((widget.controller.isActivelyMoving || widget.controller.warmingPins) &&
        cached != null) {
      return cached;
    }

    final visible = widget.controller.visiblePins;
    // No lock layering: the controller's signals pass through unchanged — nothing
    // is ever locked now, progression only ranks (#7186).
    final signals = widget.controller.signals;

    // The available visible-map width (viewport minus open panels) picks the
    // budget row: a total cap `N` split into large/mid/small caps + a trail
    // reservation (world-map.instructions.md, "Pins").
    final budget = budgetForWidth(
      widget.controller.widget.availableVisibleMapWidth,
    );
    final ranking = _getRankings(
      visible: visible,
      signals: signals,
      budget: budget,
    );

    // The large-tier eligibility gate: `available`, `joinable`, and `ongoing`
    // pins can all render as a large card; the one exclusion is the completed
    // trail star (`inProgress`), which is only ever a gold-star dot
    // (world-map.instructions.md, "Priority matrix"). Resolved here, not in
    // ranking, because it needs each pin's display state — the pins manager
    // alone distinguishes a plain `available` pin from a completed one.
    final largeEligibleIds = {
      for (final c in visible)
        if (widget.controller.displayStateOf(c) != ActivityPinState.inProgress)
          c.activityId,
    };
    // The live sessions, which keep their spot from lower-ranked cards when
    // their own card does not fit and their mid pin will show
    // ([placeLargeCards]).
    final liveSessionIds = {
      for (final c in visible)
        if (widget.controller.displayStateOf(c).isLive) c.activityId,
    };

    // Split the drawn pins by the caps. Only the heavy candidates (the pins
    // within the per-objective diversity cap) reach the two geometric passes;
    // every other drawn pin is a dot (#10315).
    //  - Large cards exist only where the width affords them (budget.large >
    //    0). The placement pass fits the candidates' footprints to the screen
    //    (no overlap, no edge spill, not under a panel or control, not over the
    //    open pin or a higher-ranked live session left without a card where
    //    the mid pass will place it),
    //    focused-first — see world-map.instructions.md (pipeline step 4). When
    //    the large cap is zero the pass yields nothing. This whole render model
    //    only runs while the camera is settled (the isActivelyMoving guard
    //    above), so there is no live-gesture case to special-case here any
    //    more (#7245).
    //  - Mid placement mirrors the large pass over the heavy candidates the
    //    cards left, by score: a mid pin that would leave the safe area, sit
    //    under a control or a placed large card, or sit on a higher-scored mid
    //    pin is demoted to a small dot.
    //  - Small takes the rest of the N-capped list, so an unfilled heavy slot
    //    flows down to the dots rather than leaving a pin undrawn.
    final tiers = ranking.splitTiers(
      placeLarge: (candidates) => _placeLarge(
        visible: visible,
        candidates: candidates,
        largeBudget: budget.large,
        midBudget: budget.mid,
        largeEligibleIds: largeEligibleIds,
        liveSessionIds: liveSessionIds,
      ).largeIds,
      placeMid: (candidates, largeIds) => _placeMid(
        visible: visible,
        candidates: candidates,
        midBudget: budget.mid,
        largeIds: largeIds,
      ).midIds,
    );

    final render = _createPinRenderer(
      context: context,
      visible: visible,
      signals: signals,
      largeIds: tiers.largeIds,
      mediumIds: tiers.midIds,
      smallIds: tiers.smallIds,
      rankedIds: ranking.ordered,
      focusedId: widget.controller.focusedActivityId,
    );
    _lastSettledRenderer = render;
    return render;
  }

  /// [WorldMapView.pinSafeArea] for the live camera. Throws when the camera
  /// isn't laid out yet, like every camera read here.
  Rect _pinSafeArea() => WorldMapView.pinSafeArea(
    mapSize: widget.controller.mapController.camera.size,
    padding: MediaQuery.paddingOf(context),
    leftOverlayWidth: widget.controller.widget.pinLeftOverlayWidth,
    rightOverlayWidth: widget.controller.widget.rightOverlayWidth,
  );

  /// What a card or mid pin keeps clear of inside [_pinSafeArea]: the course
  /// context bar and every control drawn over the map ([MapPinObstacles]).
  /// The controls are read from the last frame's layout. When one moves or
  /// resizes after it, [MapPinObstacles] notices after that frame, and the
  /// controller places the pins again once the controls settle
  /// ([WorldMapController]).
  List<Rect> _coveredRects() {
    // The map fills this view, so the view's box is the camera's space.
    // Before the view's first layout there is no box to read against.
    final viewBox = context.findRenderObject();
    return [
      ?widget.controller.widget.courseBarRect,
      if (viewBox is RenderBox && viewBox.hasSize)
        ...MapPinObstacles.instance.rectsIn(viewBox),
    ];
  }

  /// Footprint-aware placement of the large cards (pipeline step 4): projects
  /// each candidate to the screen via the live camera and keeps only those
  /// whose card fits the [_pinSafeArea], clear of the [_coveredRects] and of
  /// the cards already placed; the focused card is placed first. Falls back to
  /// the static top-N (focused first) on the rare frame where the camera isn't
  /// laid out yet. Yields nothing when [largeBudget] is zero (narrow width).
  PlacementResult _placeLarge({
    required List<QuestActivityCard> visible,
    required List<String> candidates,
    required int largeBudget,
    required int midBudget,
    required Set<String> largeEligibleIds,
    required Set<String> liveSessionIds,
  }) {
    final focusedId = widget.controller.focusedActivityId;
    final pointById = <String, LatLng>{
      for (final c in visible) c.activityId: ?c.point,
    };
    final coveredRects = _coveredRects();
    try {
      final camera = widget.controller.mapController.camera;
      return placeLargeCards(
        orderedCandidates: candidates,
        focusedId: focusedId,
        screenOffsetOf: (id) {
          final p = pointById[id];
          return p == null ? null : camera.wrappedScreenOffset(p);
        },
        cardSize: Size(
          PinTier.large.dotWidth,
          PinTier.large.dotHeight(ActivityPinState.joinable),
        ),
        safeArea: _pinSafeArea(),
        obstacleRects: coveredRects,
        largeBudget: largeBudget,
        midBudget: midBudget,
        largeEligibleIds: largeEligibleIds,
        dismissedIds: widget.controller.dismissedLargeIds,
        liveSessionIds: liveSessionIds,
      );
    } catch (_) {
      // Camera not laid out yet: static top-N (focused first), no fit test.
      // The next (camera-ready) frame does the real placement. Still honours the
      // large-tier hard gate — only joinable/ongoing pins are large-eligible —
      // and the X-dismissals (#7207), so a dismissed card cannot flash back for
      // a frame.
      final dismissed = widget.controller.dismissedLargeIds;
      final eligible = candidates
          .where((id) => !dismissed.contains(id))
          .where(largeEligibleIds.contains)
          .toList();
      return PlacementResult(
        largeIds: <String>[
          if (focusedId != null && eligible.contains(focusedId)) focusedId,
          ...eligible.where((id) => id != focusedId),
        ].take(largeBudget).toList(),
      );
    }
  }

  /// Footprint-aware placement of the mid pins, the mirror of [_placeLarge]:
  /// projects each candidate's pin tip via the live camera and admits it as
  /// `mid` only if its teardrop footprint fits the [_pinSafeArea] and overlaps
  /// none of the [_coveredRects], the placed large cards (the [largeIds]
  /// footprints, drawn above) or a higher-scored mid pin already placed —
  /// otherwise it is demoted to a small dot. Falls back to the static
  /// top-[midBudget] on the rare frame the camera isn't laid out yet (the next
  /// settle re-places geometrically). See world-map.instructions.md (pipeline
  /// step 4).
  MidPlacementResult _placeMid({
    required List<QuestActivityCard> visible,
    required List<String> candidates,
    required int midBudget,
    required Set<String> largeIds,
  }) {
    if (midBudget <= 0) return const MidPlacementResult();
    final pointById = <String, LatLng>{
      for (final c in visible) c.activityId: ?c.point,
    };
    final coveredRects = _coveredRects();
    try {
      final camera = widget.controller.mapController.camera;
      Offset? offsetOf(String id) {
        final p = pointById[id];
        return p == null ? null : camera.wrappedScreenOffset(p);
      }

      // The covered area and the placed large cards are obstacles: a mid pin
      // whose head lands under one is demoted to a dot. The card box is
      // anchored bottom-centre on its pin (topCenter marker), the same
      // footprint the large pass reserves.
      final cardSize = Size(
        PinTier.large.dotWidth,
        PinTier.large.dotHeight(ActivityPinState.joinable),
      );
      final obstacles = <Rect>[
        ...coveredRects,
        for (final id in largeIds)
          if (offsetOf(id) case final o?)
            Rect.fromLTWH(
              o.dx - cardSize.width / 2,
              o.dy - cardSize.height,
              cardSize.width,
              cardSize.height,
            ),
      ];

      return placeMidPins(
        orderedCandidates: candidates,
        focusedId: widget.controller.focusedActivityId,
        screenOffsetOf: offsetOf,
        safeArea: _pinSafeArea(),
        midBudget: midBudget,
        obstacleRects: obstacles,
      );
    } catch (_) {
      // Camera not laid out yet: budget-only, no geometry — the next
      // camera-ready frame does the real placement.
      return MidPlacementResult(midIds: candidates.take(midBudget).toSet());
    }
  }

  RankingResult _getRankings({
    required List<QuestActivityCard> visible,
    required Map<String, PinSignals> signals,
    required PinBudget budget,
  }) {
    // Rank only the in-view pins (camera bounds when available) so promotion
    // reflects what the learner is looking at.
    List<QuestActivityCard> inView = visible;
    try {
      final bounds = widget.controller.mapController.camera.visibleBounds;
      inView = cardsInView(visible, bounds);
    } catch (_) {
      // Camera not ready; rank the full filtered set.
    }

    final user = MatrixState.pangeaController.userController;
    return rankPins(
      inViewPins: inView,
      userL2: user.userL2Code,
      userCefr: user.userCefrLevel,
      progression: widget.controller.progression,
      signals: signals,
      largeBudget: budget.large,
      midBudget: budget.mid,
      smallBudget: budget.small,
      trailBudget: budget.trail,
      progressedIds: widget.controller.progressedActivityIds,
      // The multi-person "first map" deprioritize is a WORLD-map affordance:
      // in a course, the author chose those activities, so a 3+ person one
      // shouldn't be ranked down for a new learner. Gating to world also keeps
      // the pre-existing behavior now that course pins carry a real roleCount.
      isNewLearner: widget.controller.isNewLearner && widget.controller.isWorld,
      dismissedIds: widget.controller.dismissedLargeIds,
      focusedId: widget.controller.focusedActivityId,
      // Only a joined course's map has a Can-Do on show, and it is narrowed to
      // that one Can-Do.
      maxPerDiversityKey: heavyPinCapFor(
        showsOneObjective: widget.controller.selectedMissionId != null,
      ),
    );
  }

  _PinRenderer _createPinRenderer({
    required BuildContext context,
    required List<QuestActivityCard> visible,
    required Map<String, PinSignals> signals,
    required Set<String> largeIds,
    required Set<String> mediumIds,
    required Set<String> smallIds,
    required List<String> rankedIds,
    required String? focusedId,
  }) {
    final Map<String, PinTier> tiers = {};
    for (final id in largeIds) {
      tiers[id] = PinTier.large;
    }
    for (final id in mediumIds) {
      tiers[id] = PinTier.mid;
    }
    for (final id in smallIds) {
      tiers[id] = PinTier.small;
    }

    final Map<String, ActivityPinState> states = {};
    final Map<String, bool> pings = {};
    final Map<String, ActivityStarLevel> starLevels = {};
    // `available` pins the course lacks the members to start (course-scoped
    // only; null on the world map or an unjoined course → nothing dims).
    final int? available = widget.controller.courseAvailableParticipants;
    final Set<String> nonStartableIds = {};
    for (final c in visible) {
      final id = c.activityId;
      if (!tiers.containsKey(id)) continue; // beyond the cap N — not drawn

      pings[id] = signals[id]?.pinged ?? false;

      // The learner's completed stamp and the pin's resolved display state come
      // from the shared resolver in the pins manager (reuse), so the Status
      // filter and this renderer never drift: a live-session state wins the
      // colour, else a saved session layers in `inProgress`, else the plain
      // `available` default (world-map.instructions.md, "Goal Progress" / "Pin
      // state").
      starLevels[id] = widget.controller.starLevelOf(c);
      states[id] = widget.controller.displayStateOf(c);

      // Dim only plain `available` pins whose role count outruns the course's
      // members
      if (available != null &&
          states[id] == ActivityPinState.available &&
          (c.roleCount ?? 0) > available) {
        nonStartableIds.add(id);
      }
    }

    // The tutorial's chosen pin is exempt from the attention budget: at narrow
    // widths the heavy tiers empty first (world-map.instructions.md), and a step
    // asking the learner to tap ONE activity cannot point at an 8px dot. Mid is
    // the floor, never a demotion — a pin that earned large keeps it.
    final tutorialPinId = widget.controller.tutorialStarterActivityId;
    if (tutorialPinId != null && tiers[tutorialPinId] != PinTier.large) {
      tiers[tutorialPinId] = PinTier.mid;
    }
    _publishTutorialPinRect(
      id: tutorialPinId,
      tier: tutorialPinId == null ? null : tiers[tutorialPinId],
      state: tutorialPinId == null ? null : states[tutorialPinId],
      point: tutorialPinId == null
          ? null
          : visible
                .firstWhereOrNull((c) => c.activityId == tutorialPinId)
                ?.point,
    );

    return _PinRenderer(
      visible: visible,
      activityIdToStarLevel: starLevels,
      activityIdToPingStatus: pings,
      activityIdToState: states,
      activityIdToTier: tiers,
      rankedIds: rankedIds,
      focusedId: focusedId,
      nonStartableIds: nonStartableIds,
    );
  }

  /// The session's featured participants + open-seat count for [activityId],
  /// sourced per [state]: a `joinable` session reads its local room-preview
  /// (or, for a discovered/invited session, its `room_preview` summary — #7488)
  /// row; `ongoingPending` reads the learner's own live room. Every lookup is
  /// state-guarded, so a state with no participant row (`ongoingActive`,
  /// `available`, `inProgress`) does no `client.rooms` scan and returns empty.
  /// The single source shared by the mid-pin "num/num" label
  /// ([_participantCounts]) and the large card's participant row
  /// ([_snapshotLargeCard]) so the two can never drift. When the caller already
  /// holds the learner's live room (the large card resolves it for the message
  /// preview too), it passes [liveRoom] so the `ongoingPending` arm reuses it
  /// instead of re-scanning.
  ({List<String> participants, int openSlots}) _sessionParticipants(
    String activityId,
    ActivityPinState state, {
    Room? liveRoom,
  }) {
    switch (state) {
      case ActivityPinState.joinable:
        final joinableActivity = widget.controller.client
            ?.bestJoinableActivityInstance(activityId);
        final discoveredSummary = joinableActivity == null
            ? DiscoveredSessionsCache.instance.bestOpenSummary(
                activityId,
                course: widget.controller.courseRoom,
              )
            : null;
        return (
          participants:
              joinableActivity?.largeCardParticipantIds ??
              discoveredSummary?.largeCardParticipantIds ??
              const <String>[],
          openSlots:
              joinableActivity?.numRemainingRoles ??
              discoveredSummary?.openSlots ??
              0,
        );
      case ActivityPinState.ongoingPending:
        final room = liveRoom ?? widget.controller.ownLiveRoom(activityId);
        return (
          participants: room?.largeCardParticipantIds ?? const <String>[],
          openSlots: room?.numRemainingRoles ?? 0,
        );
      default:
        return (participants: const <String>[], openSlots: 0);
    }
  }

  /// How many open sessions of [activityId] the learner can join, from the
  /// same discovery cache — and course scope — the course page counts its
  /// "Open (N)" from; at least one, since the pin is joinable.
  int _openSessionCount(String activityId) {
    final open = _openSessionSummaries(activityId).length;
    return open > 0 ? open : 1;
  }

  /// The open sessions of [activityId] in that cache, in the same scope.
  List<RoomSummaryResponse> _openSessionSummaries(String activityId) {
    final cached = DiscoveredSessionsCache.instance.forActivity(
      activityId,
      course: widget.controller.courseRoom,
    );
    if (cached == null) return const [];
    final model = ActivitySessionSummariesModel(cached, activityId: activityId);
    return [for (final id in model.openSessions) ?model.getRoomSummary(id)];
  }

  /// Resolves everything [WorldMapLargeCard] needs for [card] — hydrates the
  /// plan, and sources participants/seats from the right place per state (a
  /// joinable session's room-preview/room, or the learner's own live room for
  /// Ongoing). Shared by [_largeMarkers] (the live layer) and
  /// [_updateExitingLarge] (freezing a snapshot for the card's exit
  /// animation), so both read identical data.
  LargeCardSnapshot _snapshotLargeCard(
    QuestActivityCard card,
    _PinRenderer render,
  ) {
    // Hydrate the full plan for this featured card (no-op once cached); the
    // repo listener rebuilds the map when it lands.
    final plan = WorldMapPinsManager.largeCardPlan(card);

    final state = render.stateOf(card.activityId);

    // Ongoing (pending/active) cards need the learner's own session room:
    // pending reads its participant/seat row from it (same shape as joinable's
    // room-derived row), active reads its last chat event for the message
    // preview (world-map.instructions.md, "Pin state"). Resolved once here and
    // handed to [_sessionParticipants] so the pending row doesn't re-scan.
    final liveRoom = state.isOngoing
        ? widget.controller.ownLiveRoom(card.activityId)
        : null;

    // Participants + open seats from the shared resolver (the joinable lookup
    // is state-guarded inside it, so an ongoing card no longer wastes a
    // room-preview scan it would discard).
    final (:participants, :openSlots) = _sessionParticipants(
      card.activityId,
      state,
      liveRoom: liveRoom,
    );

    return LargeCardSnapshot(
      card: card,
      state: state,
      pinged: render.pingedOf(card.activityId),
      plan: plan,
      translating: widget.controller.isTranslating(card, plan),
      liveRoom: liveRoom,
      xpEarned: widget.controller.activityXpEarned(card.activityId) ?? 0,
      participants: participants,
      openSlots: openSlots,
      openSessions: state == ActivityPinState.joinable
          ? _openSessionCount(card.activityId)
          : 0,
      // The level only where it is true: the learner's own session's, else
      // the one level every open session behind "Open (N)" shares.
      playLevel: PlayLevel.shownOnCard(
        own: liveRoom?.playLevel,
        open: state == ActivityPinState.joinable
            ? [
                for (final open in _openSessionSummaries(card.activityId))
                  open.playLevel,
              ]
            : const [],
      ),
      // Whether the learner has a saved session of it — a played card wears
      // the coin on its photo.
      starLevel: render.starLevelOf(card.activityId),
      // Dim an available card the course can't yet staff (course-scoped; the
      // renderer only ever flags `available` pins here).
      understaffed: render.nonStartableOf(card.activityId),
    );
  }

  /// #7813: a resize can raise the viewport-derived zoom-out floor above the
  /// camera's current zoom (window grown, phone rotated). Left below the floor,
  /// containLatitude rejects every camera move and panning freezes — so nudge
  /// the camera up to the new floor once the frame settles. No-op when the
  /// camera already sits at or above the floor, or before the map is laid out
  /// (reading the camera throws until then; initial zoom is above any floor).
  void _reclampCameraIfBelow(double minZoom) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = widget.controller.mapController;
      try {
        if (ctrl.camera.zoom < minZoom) {
          ctrl.move(ctrl.camera.center, minZoom);
        }
      } catch (_) {}
    });
  }

  void _onExitedMarker(String activityId) {
    if (mounted) setState(() => _dotExits.finishExit(activityId));
  }

  void _onExitedLargeCardMarker(String activityId) {
    if (mounted) {
      setState(() => _largeExits.finishExit(activityId));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tileRetries.dispose();
    _tileHttpClient.close();
    _mapKeyboardFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;

    final warming = widget.controller.warmingPins;

    // Resolve which pins to draw and each one's tier/state/pinged/star-tier once
    // per frame, then lay out the layers from it.
    final render = _resolvePinRender(context);

    // Tell the worldMap tutorial whether the map is drawing anything — this is
    // where the camera decides what is visible at all. A boolean rather than the
    // pin set: this runs every frame.
    widget.controller.publishTutorialPinState(
      hasAnyPins: render.visible.any((c) => c.point != null),
    );

    // Detect newly-gone pins before building the marker layers.
    _updateExiting(render);

    // Resolve every current large card's data once (shared by the live layer
    // and the exiting-large tracker) and detect newly-gone large cards.
    final currentLarge = {
      for (final c in render.largeCards)
        c.activityId: _snapshotLargeCard(c, render),
    };
    _updateExitingLarge(currentLarge);

    // ExcludeSemantics (#8013): flutter_map taps the map through a plain
    // `GestureDetector` (PositionedTapDetector2) that never sets
    // `excludeFromSemantics`, so it publishes a tap action over the map's
    // whole hit area — the entire viewport. Flutter web renders a tappable
    // semantics node as `role=button` with `pointer-events: all`, so with the
    // semantics tree on (staging forces it via ENABLE_SEMANTICS; Flutter also
    // enables it for assistive tech) that one node blankets every DOM
    // platform view layered over the map — the activity plan's YouTube
    // `<iframe>`, an uploaded `<video>` — and swallows the mouse events those
    // embeds need, leaving their own controls dead.
    //
    // This exclusion is permanent: the upstream fix was declined
    // (fleaflet/flutter_map#2236 — wrapping the map in ExcludeSemantics is
    // their recommended workaround), and narrower cuts do NOT clear it
    // (excluding just the attribution, unmerging this container) — the
    // offending node is flutter_map's own map-level tap detector. The pins'
    // semantics, which this drops with everything else, are re-authored
    // OUTSIDE this subtree by [PinSemanticsLayer] in the view's outer Stack
    // (#7591).
    final map = ExcludeSemantics(
      // Any pointer-down on the map drops text-input focus, so tapping or
      // panning the map closes the search bar's keyboard — on a narrow screen
      // an open keyboard pins most of the viewport (#7635). Listener observes
      // without consuming, so pin taps and map gestures are unaffected. (Pin
      // FOCUS is separate and deliberately not cleared by map taps — see the
      // note on MapOptions below.)
      child: Listener(
        onPointerDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        // Trackpad pinch — the gesture flutter_map itself ignores on the
        // web ([claimTrackpadPinch]).
        onPointerSignal: (event) =>
            claimTrackpadPinch(event, widget.controller.pinchZoom),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The zoom-out floor is viewport-derived (#7813): out to where one
            // world copy would become smaller than the map's height or width,
            // whichever binds first. The height term is also what keeps
            // containLatitude from rejecting every move (freezing all panning)
            // when the ±90 band is shorter than the viewport — the old fixed
            // floor of 3 guarded that for desktop but left phones unable to
            // pull back to the world. A resize can raise the floor above the
            // current zoom (window grown, rotation); re-clamp the camera then,
            // or panning freezes exactly as above.
            final minZoom = WorldMapConstants.minZoomFor(constraints.biggest);
            _reclampCameraIfBelow(minZoom);
            // Locals so _ShimmerLayer can wrap them without duplicating their
            // construction.
            final Widget dotLayer = DotMarkersLayer(
              nonLargeCards: render.nonLargeCards,
              stateOf: render.stateOf,
              nonStartableOf: render.nonStartableOf,
              tierOf: render.tierOf,
              starLevelOf: render.starLevelOf,
              pingedOf: render.pingedOf,
              activeActivityInstance: widget.controller.ownLiveRoom,
              markerBox: _markerBox,
              markerAlignment: _markerAlignment,
              sessionParticipants: (a, b) => _sessionParticipants(a, b),
              focusedId: render.focusedId,
              onTap: widget.controller.openActivity,
              // markEntered returns true only the first build a pin appears
              // — it animates in then, and holds full scale through the
              // State recreations MarkerLayer causes mid-gesture (#8136).
              animateInOf: _dotExits.markEntered,
            ).layer();
            // No stamp layer (#9559): a played activity with nothing live is
            // drawn AS its stamp by its own pin; a live card shows it on its
            // photo, and a live mid pin doesn't mark it.
            final Widget largeLayer = LargeMarkersLayer(
              largeCards: render.largeCards,
              currentLarge: currentLarge,
              focusedId: render.focusedId,
              onTap: widget.controller.openActivity,
              onClose: widget.controller.dismissLargeCard,
              animateInOf: _largeExits.markEntered,
            ).layer();
            // Base tiles: Stadia's light or dark style by theme — see
            // [MapTiles] and world-map-tiles.instructions.md. Changing the
            // theme changes the URL, which makes flutter_map reload the tiles.
            //
            // Retina (@2x) is OFF (#7937): @2x is ~4x the pixels per tile,
            // so a slow tile is a visible gap. Labels are slightly softer on
            // HiDPI as a result; legible on-brand labels are a later-phase
            // goal anyway, where they cost nothing.
            final tileLayer = TileLayer(
              urlTemplate: MapTiles.urlTemplate(brightness),
              retinaMode: false,
              // How far outside the view a tile survives pruning. flutter_map
              // covers a still-loading level by scaling a neighbouring level it
              // already holds (TileImageView._retainAncestor), so the fallback
              // is only as good as what is still in memory; the default 2 drops
              // ancestors partway through a long move, leaving nothing to scale
              // and the background showing through in tile-shaped squares.
              // Retention only — the LOAD range is driven by `panBuffer`, which
              // stays at its default, so this costs memory and zero extra tile
              // requests (which matters when the provider bills per tile).
              keepBuffer: 5,
              userAgentPackageName: 'com.talktolearn.chat',
              // The API key and contact-URL User-Agent on native, and non-2xx
              // responses as hard errors — see [_tileProvider].
              tileProvider: _tileProvider,
              errorTileCallback: _onTileError,
              // A failed tile paints transparent, so the themed map
              // background (#7937) shows through — a hard block degrades
              // to uniform paper, not a grey flash, in both themes.
              errorImage: MemoryImage(TileProvider.transparentImage),
              // A failed tile that leaves the pruning margin is dropped and
              // re-fetched if it comes back (the default `none` pins it for
              // the session). That is only the off-screen half: flutter_map
              // never reloads a failed tile that stays in view, so
              // connectivity failures are also retried in place — see
              // [_tileRetries] (#8844).
              evictErrorTileStrategy:
                  EvictErrorTileStrategy.notVisibleRespectMargin,
            );
            // Registered so the tutorial can turn a pin's LatLng into screen
            // coordinates: `wrappedScreenOffset` answers in the map's own
            // space, and this box is what converts that to global.
            return TutorialTarget(
              targetId: TutorialTargetIds.worldMapViewport,
              child: FlutterMap(
                mapController: widget.controller.mapController,
                options: MapOptions(
                  // The persistent instance keeps its own camera across
                  // navigation, so no external camera-state restore is needed.
                  initialCenter:
                      widget.controller.widget.initialCenter ??
                      const LatLng(20, 0),
                  initialZoom: widget.controller.widget.initialZoom ?? 3,
                  minZoom: minZoom,
                  maxZoom: widget.controller.worldMaxZoom,
                  // Clamp latitude only — leaving longitude free so the user can pan
                  // east-west and the world wraps seamlessly ("rotate the world
                  // around"). Epsg3857 replicates longitude, so tiles and markers
                  // repeat across world copies automatically. A longitude-bounded
                  // `contain`/`containCenter` pins the camera when zoomed out and hides
                  // content behind the left column with no way to pan it out.
                  cameraConstraint: const CameraConstraint.containLatitude(
                    90,
                    -90,
                  ),
                  // Un-tiled map area — every gap a zoom opens up before its
                  // tiles arrive — paints this. flutter_map's default is a
                  // light grey (#E0E0E0), which is what makes a zoom
                  // "flashbang" a dark-theme user (#7937).
                  backgroundColor: MapTiles.background(brightness),
                  // Scroll-wheel zoom stays flutter_map's: it applies each wheel
                  // event immediately, which is what direct manipulation should
                  // do. An eased, cursor-anchored version was tried for #7937
                  // and felt delayed and jumpy next to this — the ease showed up
                  // as input lag, not as calm. Only the programmatic glides
                  // (focus button, world reset) were slowed.
                  interactionOptions: WorldMapConstants.interactionOptions(
                    keyboardFocusNode: _mapKeyboardFocusNode,
                  ),
                  // Tapping empty map does not clear focus — a focus is cleared only by
                  // closing its panel or focusing another (world-map.instructions.md).
                  // World pins are viewport-bounded: load once the camera is ready, then
                  // re-load (debounced) as the user pans/zooms. Course pins are
                  // context-bound and unaffected.
                  onMapReady: widget.controller.loadWorldPins,
                  onPositionChanged: (_, hasGesture) =>
                      widget.controller.onMapPositionChanged(hasGesture),
                ),
                children: [
                  tileLayer,
                  // world_v2: activity pins by relevance tier + state, capped by the
                  // width-driven budget. Small/mid dots render individually (no
                  // clustering); the large featured cards render unclustered above so
                  // they're always visible.
                  // A Mission's completed stamps web out the words the learner
                  // used in them. Under the activity-card map a card keeps its
                  // words to itself: only bare stamps web out.
                  if (kStampWordWeb &&
                      widget.controller.selectedMissionId != null)
                    StampWordWebLayer(
                      cards: [
                        ...render.nonLargeCards,
                        if (!kMapActivityCards) ...render.largeCards,
                      ],
                      savedActivityIds: widget.controller.savedActivityIds,
                      wordsFor: widget.controller.stampWordsFor,
                    ),
                  // The world view (org world-view doc): outside any course
                  // and above the cities, the map shows the learner's
                  // courses as ships and the cities along their trips, and
                  // no activity pins; inside a course or a city the pin
                  // layers below take over.
                  if (widget.controller.worldOverview)
                    WorldViewLayer(
                      view: widget.controller.worldViewShown,
                      // A tap opens the city's or the ship's card; the card
                      // carries the next step: Explore brings the map down
                      // into the city, and a ship's card opens its course
                      // (aboard) or the course's preview to join (org
                      // world-view doc).
                      onCityTap: widget.controller.selectWorldCity,
                      onShipTap: widget.controller.selectWorldShip,
                      openCard: _worldCard(context),
                    ).layer()
                  else
                    _ShimmerLayer(active: warming, child: dotLayer),
                  // Dying pins (a separate layer) so they don't disturb the live pins
                  // while animating out.
                  ExitingMarkersLayer(
                    exiting: _dotExits.exiting,
                    markerBox: _markerBox,
                    markerAlignment: _markerAlignment,
                    onExited: _onExitedMarker,
                  ).layer(),
                  // Dying large cards (demoted, or bumped out) shrinking away beneath
                  // the live layer.
                  ExitingLargeMarkersLayer(
                    exitingLarge: _largeExits.exiting,
                    onExited: _onExitedLargeCardMarker,
                  ).layer(),
                  // Large cards (always visible): the featured cards the width affords.
                  if (!widget.controller.worldOverview)
                    _ShimmerLayer(active: warming, child: largeLayer),
                  // On a phone the analytics bar's band ends the map at the
                  // top, as it does for the notices under it.
                  MapCreditsSlot(
                    phoneLayout: !FluffyThemes.isColumnMode(context),
                    topBandHeight: FluffyThemes.isColumnMode(context)
                        ? 0.0
                        : WorldAnalyticsBar.expandedHeight + 24.0,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    // The on-map zoom-out / World control (#7086): pins and search only zoom the
    // camera IN, so this is the way back out. Pinned to the viewport bottom-right
    // and kept there when a right panel opens (#7166): the 88px cluster gutter
    // reserved beside the right column leaves room, so the controls no longer
    // slide left with the panel. (rightOverlayWidth still pads the camera fit in
    // world_map.dart so focal content lands in the uncovered area; only this
    // on-map chrome stays fixed.) Shown on world and course maps.
    // Column mode only: on a narrow screen the bottom chrome (the nav widget +
    // search bar) owns this corner, pinch handles zoom, and the rail's World
    // item is the reset — the Google Maps mobile pattern (no on-map +/- there).
    final Widget controls = FluffyThemes.isColumnMode(context)
        ? Positioned(
            right: 12,
            bottom: 28,
            // Tab reaches the controls before the map's single stop (#8810).
            child: FocusTraversalOrder(
              order: WorkspaceOrder.mapControls.focusOrder,
              child: MapPinObstacle(
                child: _MapZoomControls(controller: widget.controller),
              ),
            ),
          )
        : const SizedBox.shrink();

    // The top-left slot belongs to the WORLD map's search + filter overlay. A
    // selected course takes it over with the course context bar (#8736,
    // reversing #7716): the scoped map has to say which course scopes it, and
    // the search bar reading as the map's own control is half of that
    // distinction. Three states, one slot — world: the overlay; course with
    // its panel open: nothing (the panel names the course); course with the
    // panel closed: the context bar. The overlay's empty-view card survives
    // into course scope under the bar, because the pills and query still
    // apply there and it carries the only lever back out of an emptied map
    // (world-map.instructions.md).
    //
    // The overlay lives in the EXPOSED map sliver: right of the open left
    // panels, clear of the right column / the top-right cluster gutter (a fixed
    // 360 slid under the cluster and off-screen whenever panels squeezed the
    // sliver — the surviving overlap in #7088). Below a usable width it hides
    // entirely; close a panel to search.
    final courseScopeSpaceId = widget.controller.widget.courseScopeSpaceId;
    final courseBarRect = widget.controller.widget.courseBarRect;
    // Inset by the PANEL CARD's own margin, not a literal of its own: this
    // slot carries the course context bar, which is the course panel's header
    // with the panel closed, so the closed bar's left edge has to land exactly
    // where the open panel's card edge does. A 12 here against the card's 8
    // put the minimized bar 4px right of the panel it replaces (#8816).
    final searchLeft =
        widget.controller.widget.leftOverlayWidth + PanelCard.margin.left;
    // The slot's ideal width. One value now: the course context bar left this
    // slot for the course panel's own (#9037), so what remains is the search
    // overlay and — in course scope — the empty-view card, which reads well at
    // the same width.
    const slotIdeal = 360.0;
    final searchWidth = math.min(
      slotIdeal,
      MediaQuery.sizeOf(context).width -
          searchLeft -
          math.max(
            widget.controller.widget.rightOverlayWidth,
            WorkspaceShell.clusterGutter,
          ) -
          PanelCard.margin.right,
    );
    // The map's semantic container is ANCHORED to a thin strip at the far
    // right edge (#8755): VoiceOver ignores DOM order for overlapping
    // positioned siblings and sorts them by horizontal center (verified by
    // live DOM mutation), so a full-bleed container always read mid-sweep
    // regardless of sort keys. The strip's center sits past the user
    // cluster's, so the map group sorts last. Its children — the semantic
    // mirrors (pins #7591, attribution #8753) and the real zoom controls —
    // overflow leftward to their true positions through
    // [MapSemanticsAnchor], whose render object is both the group's
    // semantics boundary and a beyond-bounds hit-tester (a chain of
    // framework proxies can't do this: each strip-sized proxy re-rejects
    // out-of-bounds pointer hits). The search/context slot stays outside as
    // its own keyed sibling under WorkspaceOrder.mapChrome. The visual map is
    // a plain sibling underneath (its own semantics are excluded — #8013).
    return LayoutBuilder(
      builder: (context, viewConstraints) => Stack(
        children: [
          Positioned.fill(child: map),
          // The veil the map fades behind when it moves to another city
          // (WorldMapController.mapVeiled): the themed paper, over the tiles
          // and under the chrome, never a pointer target.
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<bool>(
                valueListenable: widget.controller.mapVeiled,
                builder: (context, veiled, _) => AnimatedOpacity(
                  opacity: veiled ? 1.0 : 0.0,
                  duration: WorldMapController.fadeDuration,
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: semanticsAnchorWidth,
            child: MapSemanticsAnchor(
              label: L10n.of(context).activityMapLabel,
              sortKey: WorkspaceOrder.map.sortKey,
              fullSize: viewConstraints.biggest,
              child: Stack(
                children: [
                  // Screen-reader pins (#7591): the map subtree above is
                  // ExcludeSemantics'd (#8013), so the drawn pins' names and tap
                  // actions are re-authored here, outside it. The layer is
                  // pointer-transparent — pointer behavior stays with the real pins.
                  Positioned.fill(
                    child: PinSemanticsLayer(
                      mapController: widget.controller.mapController,
                      cards: render.keyboardOrder,
                      stateOf: render.stateOf,
                      onTap: widget.controller.openActivity,
                      // Seat summary for live pins (#8753) — the same derivation the
                      // drawn seat circles use, so announced and drawn never drift.
                      liveDetailOf: (card) {
                        final state = render.stateOf(card.activityId);
                        if (state != ActivityPinState.joinable &&
                            state != ActivityPinState.ongoingPending) {
                          return null;
                        }
                        final (:participants, :openSlots) =
                            _sessionParticipants(card.activityId, state);
                        final total = participants.length + openSlots;
                        if (total == 0) return null;
                        return L10n.of(
                          context,
                        ).participantsOfTotal(participants.length, total);
                      },
                      markDetailOf: (card) {
                        final l10n = L10n.of(context);
                        final xp =
                            widget.controller.activityXpEarned(
                              card.activityId,
                            ) ??
                            0;
                        final marks = [
                          // The announced title is the listing's, whatever
                          // the drawn card's plan says.
                          if (widget.controller.isTranslating(card, null))
                            l10n.translatingLabel,
                          if (render.pingedOf(card.activityId))
                            l10n.pingedLabel,
                          if (xp > 0)
                            l10n.activityCompletedWithXp(
                              l10n.activityCompleted,
                              NumberFormat.decimalPattern(
                                Localizations.localeOf(context).toLanguageTag(),
                              ).format(xp),
                            ),
                        ];
                        return marks.isEmpty ? null : marks.join(', ');
                      },
                    ),
                  ),
                  // Screen-reader mirror of the map attribution (#8753): the visual
                  // control draws inside the ExcludeSemantics'd map subtree, so the
                  // map credits (#8603) were unreachable by AT. Same trick as the
                  // pins — a semantics-only node at its position, pointer-
                  // transparent, whose semantic tap opens Stadia's attribution
                  // page, which credits all three sources.
                  Positioned(
                    left: PlatformInfos.isMobile ? 12 : 8,
                    bottom: PlatformInfos.isMobile ? 12 : 8,
                    width: 32,
                    height: 32,
                    child: Semantics(
                      link: true,
                      label: L10n.of(context).mapCreditsLabel,
                      hitTestBehavior: ui.SemanticsHitTestBehavior.transparent,
                      onTap: () => launchUrlString(MapTiles.credits.first.url),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  controls,
                ],
              ),
            ),
          ),
          // The "Course preview" pill (#7826), centered over the exposed map
          // on both form factors — below the analytics bar band on narrow, in
          // the top margin on wide (where the search slot empties, below).
          // A blocked-map note stacks under it in the same place.
          Positioned(
            top: 0,
            left: widget.controller.widget.leftOverlayWidth,
            right: widget.controller.widget.rightOverlayWidth,
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  top: FluffyThemes.isColumnMode(context)
                      ? 12.0
                      : WorldAnalyticsBar.expandedHeight + 24.0,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ValueListenableBuilder<MapContext>(
                      valueListenable: MapContextController.notifier,
                      builder: (context, mapContext, _) =>
                          mapContext is CoursePreviewMapContext
                          ? const MapPinObstacle(child: CoursePreviewBanner())
                          : const SizedBox.shrink(),
                    ),
                    const MapPinObstacle(
                      child: FilteredNetworkNote(
                        category: NetworkHostCategory.map,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Column mode only: on a narrow screen the search rides the floating
          // bar above the nav widget instead (the shell mounts it — see
          // routing.instructions.md → Single-column search bar), and this
          // top-left spot belongs to the analytics bar.
          if (FluffyThemes.isColumnMode(context) && searchWidth >= 220)
            Positioned(
              // Below the course context bar when it is drawn: the collapsed
              // course panel is not part of the left overlay (#9291), so the
              // slot starts under the bar instead of beside it. The bar's
              // rect already carries the top safe area.
              top: courseBarRect?.bottom ?? 12,
              left: searchLeft,
              width: searchWidth,
              // Tab-ranked with its browse key: after the cluster, before the
              // map's controls and stop (#8810). Its search box, filter row and
              // whatever card or notice hangs under them each mark themselves
              // as drawn over the map (#10319).
              child: FocusTraversalOrder(
                order: WorkspaceOrder.mapChrome.focusOrder,
                // Under a course PREVIEW the slot goes empty (#7826): world
                // search would contradict the scoped pins; the banner is the
                // label.
                child: ValueListenableBuilder<MapContext>(
                  valueListenable: MapContextController.notifier,
                  builder: (context, mapContext, child) =>
                      mapContext is CoursePreviewMapContext
                      ? const SizedBox.shrink()
                      : child!,
                  // A course scope takes the slot's SEARCH away — the search
                  // bar reading as the map's own control is half of what tells
                  // a scoped map from the world map (#8736) — but not the
                  // empty-view card: the pills still apply in course scope, so
                  // without it an emptied course map has no visible lever back
                  // (#8401's dead end). Naming the course is the course
                  // panel's own job now, in either of its states (#9037).
                  // On the world map an open activity takes the search away
                  // too (#9402); the map keeps its query and pills meanwhile.
                  child: courseScopeSpaceId != null
                      ? SafeArea(
                          top: courseBarRect == null,
                          child:
                              widget.controller.emptyVerdict ==
                                  MapEmptyVerdict.none
                              ? const SizedBox.shrink()
                              : MapPinObstacle(
                                  child: WorldMapEmptyViewCard(
                                    sortKey: WorkspaceOrder.mapChrome.sortKey,
                                    verdict: widget.controller.emptyVerdict,
                                    canZoomOut: widget.controller.canZoomOut,
                                    onWidenSearch:
                                        widget.controller.widenFilters,
                                    onZoomOut: widget.controller.revealMatches,
                                  ),
                                ),
                        )
                      : WorldMapView.activityHidesSearch(
                          widget.controller.focusedActivityId,
                        )
                      ? const SizedBox.shrink()
                      : WorldMapSearchOverlay(
                          filter: widget.controller.filter,
                          updateQuery: widget.controller.setQuery,
                          // Widen = clear every pill to All (language is fixed by
                          // settings; zoom-out is the empty card's other lever).
                          onWidenSearch: widget.controller.widenFilters,
                          setCefrLevel: widget.controller.setCefrLevel,
                          setPartySize: widget.controller.setPartySize,
                          setStatus: widget.controller.setStatus,
                          results: render.visible,
                          onResultTap: widget.controller.flyTo,
                          // Outside any course the results are courses.
                          courseResults: widget.controller.worldOverview
                              ? widget.controller.worldShipMatches
                              : const [],
                          onCourseResultTap: widget.controller.selectWorldShip,
                          onReset: widget.controller.resetFilters,
                          emptyVerdict: widget.controller.emptyVerdict,
                          canZoomOut: widget.controller.canZoomOut,
                          // "Zoom out" goes all the way out, to the view
                          // that shows the most matching pins in the map no
                          // panel covers (#8121, #10372).
                          onZoomOut: widget.controller.revealMatches,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The width of the map's semantics anchor strip at the right edge (#8755).
/// Small enough to sit past the user cluster's horizontal center at any
/// window width, large enough that assistive tech does not drop it as
/// zero-sized.
const double semanticsAnchorWidth = 8.0;

/// The map group's right-edge semantics anchor (#8755). Lays itself out at
/// the strip size its parent gives it but its child at [fullSize],
/// right-aligned, so the child's content keeps its true on-screen position.
/// Its render object is the group's semantics boundary — the node's rect
/// (what VoiceOver sorts overlapping siblings by) is the strip — and it
/// hit-tests the child beyond its own bounds, which a stack of framework
/// proxies cannot: every strip-sized proxy (Semantics, OverflowBox)
/// re-rejects out-of-bounds pointer positions, so clickable children like
/// the zoom controls would go dead.
class MapSemanticsAnchor extends SingleChildRenderObjectWidget {
  const MapSemanticsAnchor({
    super.key,
    required this.label,
    required this.sortKey,
    required this.fullSize,
    required Widget super.child,
  });

  final String label;
  final SemanticsSortKey sortKey;
  final Size fullSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMapSemanticsAnchor(
        label: label,
        sortKey: sortKey,
        fullSize: fullSize,
        textDirection: Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMapSemanticsAnchor renderObject,
  ) {
    renderObject
      ..label = label
      ..sortKey = sortKey
      ..fullSize = fullSize
      ..textDirection = Directionality.of(context);
  }
}

class RenderMapSemanticsAnchor extends RenderShiftedBox {
  RenderMapSemanticsAnchor({
    required String label,
    required SemanticsSortKey sortKey,
    required Size fullSize,
    required TextDirection textDirection,
  }) : _label = label,
       _sortKey = sortKey,
       _fullSize = fullSize,
       _textDirection = textDirection,
       super(null);

  String _label;
  set label(String value) {
    if (value == _label) return;
    _label = value;
    markNeedsSemanticsUpdate();
  }

  SemanticsSortKey _sortKey;
  set sortKey(SemanticsSortKey value) {
    if (value == _sortKey) return;
    _sortKey = value;
    markNeedsSemanticsUpdate();
  }

  Size _fullSize;
  set fullSize(Size value) {
    if (value == _fullSize) return;
    _fullSize = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsSemanticsUpdate();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final child = this.child!;
    child.layout(BoxConstraints.tight(_fullSize));
    (child.parentData! as BoxParentData).offset = Offset(
      size.width - _fullSize.width,
      0,
    );
  }

  // The child overflows the strip by design; skip the own-bounds check a
  // RenderBox does before consulting children.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..label = _label
      ..textDirection = _textDirection
      ..sortKey = _sortKey;
  }
}

/// Wraps a pin layer in the app's shimmer palette while [active] (the L1 warmup
/// — see [WorldMapController.warmingPins]), else renders it untouched.
class _ShimmerLayer extends StatelessWidget {
  final bool active;
  final Widget child;

  const _ShimmerLayer({required this.active, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    final scheme = Theme.of(context).colorScheme;
    return Shimmer.fromColors(
      baseColor: scheme.surfaceContainerHighest,
      highlightColor: scheme.surface,
      child: child,
    );
  }
}

/// The on-map zoom controls (#7086): a small bottom-right stack with a World
/// reset (the one obvious "zoom out to everything", since pins/search only ever
/// zoom the camera IN) and +/- zoom steps. Camera-only — it never changes the
/// open panels or the course scope.
class _MapZoomControls extends StatelessWidget {
  final WorldMapController controller;

  const _MapZoomControls({required this.controller});

  /// The live camera zoom, or null before the map is laid out (reading the
  /// camera throws until then) — null leaves both step buttons enabled.
  double? _currentZoom() {
    try {
      return controller.mapController.camera.zoom;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Material(
      elevation: 2.0,
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(8.0),
      // Re-evaluate the +/- enabled state as the camera zooms (pinch, scroll,
      // or the glide) so each button greys out at its limit (#7171). Scoped to
      // this small stack via the map event stream rather than a full-view
      // rebuild; the World reset stays enabled (it re-centers, not just zooms).
      child: StreamBuilder(
        stream: controller.mapController.mapEventStream,
        builder: (context, _) {
          final zoom = _currentZoom();
          final canZoomIn = zoom == null || WorldMapConstants.canZoomIn(zoom);
          // The zoom-out floor is viewport-derived (#7813), so read the live
          // one off the controller rather than a constant.
          final canZoomOut =
              zoom == null ||
              WorldMapConstants.canZoomOut(zoom, controller.minZoom);
          // M3's own focus overlay on these measures 1.2:1 (#8880).
          final focusRing = ButtonStyle(
            side: FocusRingTapTarget.ringSideProperty(context),
          );
          return Semantics(
            label: l10n.mapZoomLabel,
            container: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.public),
                  tooltip: l10n.resetMapView,
                  style: focusRing,
                  onPressed: controller.resetToWorld,
                ),
                Divider(height: 1.0, color: theme.colorScheme.outlineVariant),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: l10n.zoomIn,
                  style: focusRing,
                  onPressed: canZoomIn ? () => controller.zoomBy(1) : null,
                ),
                IconButton(
                  icon: const Icon(Icons.remove),
                  tooltip: l10n.zoomOut,
                  style: focusRing,
                  onPressed: canZoomOut ? () => controller.zoomBy(-1) : null,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
