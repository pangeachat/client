import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_discovery.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/activity_map_repo.dart';
import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/trailing_throttle.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
import 'package:fluffychat/routes/world/joined_objective_cache.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/routes/world/world_map_signals.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// The pure rule behind [WorldMapPinsManager.loadSessionParticipants]'s room
/// selection (#8045).
///
/// A room never filled ([everFilled] false) earns a refill while its seats are
/// still resting on unloaded membership ([hasUnresolvedSeats]) — the startup
/// case, where no `m.room.member` event has been read back into room state at
/// all. A room already filled earns one only when its joined-member count has
/// *moved* ([filledAtJoinedCount] vs [joinedCount]): sync merges the room
/// summary even for the partial rooms whose member events it skips, so a moved
/// count is real evidence that someone joined or left since. Comparing against
/// the count at fill time — rather than asking whether the loaded list looks
/// complete — is what keeps this loop-free: a room whose count the server
/// reports inconsistently re-qualifies once and then never again.
@visibleForTesting
bool needsParticipantRefill({
  required bool everFilled,
  required int? filledAtJoinedCount,
  required int? joinedCount,
  required bool hasUnresolvedSeats,
}) => everFilled ? filledAtJoinedCount != joinedCount : hasUnresolvedSeats;

/// Minimum spacing between empty-cache self-heal rebuilds of the objective
/// cache. A set-change rebuild (course join/leave) is never subject to it —
/// only the "resolved nothing while courses exist" retry, which would
/// otherwise re-fire on every rate-limited sync for a learner whose joined
/// courses are all unresolvable (e.g. orphaned quest plans, #8083).
const Duration kEmptyObjectiveCacheRetryCooldown = Duration(seconds: 30);

/// The pure rule behind [WorldMapPinsManager.shouldRebuildObjectiveCache]
/// (#8083). A set change (join/leave) rebuilds immediately; the empty-cache
/// self-heal retries only once [kEmptyObjectiveCacheRetryCooldown] has passed
/// since the last completed rebuild ([lastRebuildAt] null means none has run,
/// so the retry is due). Never while a rebuild is already in flight.
@visibleForTesting
bool shouldRebuildObjectiveCacheNow({
  required bool rebuilding,
  required bool setChanged,
  required bool emptyButHasCourses,
  required DateTime? lastRebuildAt,
  required DateTime now,
}) {
  if (rebuilding) return false;
  if (setChanged) return true;
  if (!emptyButHasCourses) return false;
  return lastRebuildAt == null ||
      now.difference(lastRebuildAt) >= kEmptyObjectiveCacheRetryCooldown;
}

/// The joinable facts behind the map's discovered sessions — derived from the
/// cached previews ([DiscoveredSessionsCache]) at every signal recompute, never
/// snapshotted by the discovery pass (#8895). The open-to-join gate resolves a
/// thin v3 ref's seat count through plan hydration, which lands AFTER the pass
/// that fetched the preview; a fact frozen then kept a full session's pin green
/// while its card row and its start page — both reading the same gate live —
/// showed no seats and no Join. While hydration is pending the seats are
/// unknown and the gate is presence-only, so it only ever tightens as data
/// arrives, never loosens. Rooms the learner [isJoined] carry their own
/// local facts, so they are skipped. One fact per open session, all stamped
/// [nowMs] — the recompute that derived it; a discovered session carries no
/// recency of its own. Under a course scope, [listedRoomIds] — the sessions
/// that course lists as its own `m.space.child` rooms — keeps a session from
/// another course off this course's pins (#9026); null is the world map. See
/// [DiscoveredSessionsCache.forActivity].
@visibleForTesting
List<ActivitySessionFacts> discoveredSessionFacts(
  Map<String, Map<String, RoomSummaryResponse>> previewsByActivity, {
  required bool Function(String roomId) isJoined,
  required int nowMs,
  Set<String>? listedRoomIds,
}) => [
  for (final activity in previewsByActivity.entries)
    for (final room in activity.value.entries)
      if (!isJoined(room.key) &&
          (listedRoomIds?.contains(room.key) ?? true) &&
          room.value.isActivityOpenToJoin)
        ActivitySessionFacts(
          activityId: activity.key,
          holdsRole: false,
          collectedGoals: 0,
          totalGoals: 0,
          joinable: true,
          lastEventMs: nowMs,
        ),
];

class WorldMapPinsManager {
  WorldMapPinsManager({this.onPinsReread, this.isMapShowing});

  /// The pins were read again and may carry new text, or stopped being read
  /// and so stopped [isTranslating], with no load behind it.
  final VoidCallback? onPinsReread;

  /// Whether the learner can see the map ([PendingTranslationReread.isShowing]).
  final bool Function()? isMapShowing;

  static final ValueNotifier<bool> notifier = ValueNotifier<bool>(false);

  static void set(bool open) {
    if (notifier.value != open) notifier.value = open;
  }

  /// Clears the process-global [pingedActivityIds] so a later map, or a
  /// course page opened without one, never reads this map's stale pings.
  void dispose() {
    // A load still running must not start a re-read nobody would cancel.
    _courseLoad = Object();
    _translationReread?.cancel();
    pingedActivityIds.value = const {};
  }

  /// The activity pins currently shown — the active context's set (the whole
  /// world, or a selected quest's activities). Thin: id, title, point.
  List<QuestActivityCard> _pins = [];

  /// The course load [_pins] is waiting for, null on the world map. Course
  /// reads can finish out of order, so one the learner has since left must not
  /// put its pins on the map.
  Object? _courseLoad;

  /// Counts the world reads, and the latest one whose answer reached the map.
  int _worldLoads = 0;
  int _worldLoadShown = 0;

  /// Repeats the read behind [_pins] while its cards are being translated.
  PendingTranslationReread<Object>? _translationReread;

  Map<String, PinSignals> _signals = {};

  /// The learner's goal checkmarks per activity — the pins' checkmark display
  /// and the trail the ranking reserves slots for.
  Map<String, int> _userStars = {};

  /// [_userStars] with each in-scope course's shown activities credited across
  /// their copies — the trail [progressedActivityIds] reads. Recomputed with
  /// the progression.
  Map<String, int> _creditedStars = {};

  /// Activity XP per activity (its sessions' credited XP plus goal
  /// checkmarks, saved or still running) — what a finished card's coin shows.
  Map<String, int> _xpByActivity = {};

  /// Activities the learner has finished
  /// ([QuestsClientExtension.finishedActivityIds]) — what the completed stamp
  /// marks: finishing an activity, not filling every goal. Precomputed once
  /// per sync so a pin's display state is a set lookup rather than a rooms
  /// rescan per pin.
  Set<String> _savedActivityIds = {};

  /// The shared next-Mission resolution the relevance band ranks toward, resolved
  /// from the objective cache's outlines and the learner's XP. Recomputed where its
  /// inputs change — the objective cache rebuilds (course join/leave) and the
  /// learner's XP changes on room sync — NOT per frame. See
  /// world-map.instructions.md.
  ProgressionResolution _progression = ProgressionResolution.empty;

  /// Learning-objective ids across the learner's joined courses, for relevance
  /// banding. Rebuilt async on course join/leave (see [_maybeRebuildObjectiveCache]).
  final JoinedObjectiveCache _objectiveCache = JoinedObjectiveCache();

  /// The joined-course ROOM ids [_objectiveCache] was last (re)built from. The
  /// initial build happens on client-set, but the joined-course rooms (or their
  /// outlines) may not be ready yet; tracking the set lets the sync listener
  /// rebuild when it changes — or when a prior build resolved nothing — instead
  /// of the banding + gate staying blank for the whole session. Room ids, not
  /// quest uuids: a second room of an already-joined quest leaves the uuid set
  /// unchanged and would silently skip the rebuild (#8087).
  Set<String> _objectiveCacheRoomIds = const {};

  /// Whether the objective cache has finished a build — what lets an empty
  /// resolution mean "no joined course" rather than "not loaded yet".
  bool _objectiveCacheBuilt = false;

  /// Each joined course's copy revision at the last rebuild (0 = no copy): a
  /// teacher's publish changes that course's outline, so it counts as a
  /// change of the joined set.
  Map<String, int> _objectiveCacheCopyRevisions = const {};

  /// The quest uuids of those same joined courses, kept solely for
  /// [ensureScopedCourseOutline]: the map's course scope carries a quest uuid
  /// (CourseMapContext), so "is this course already in the cache?" is a
  /// quest-uuid question even though the cache itself keys by room id.
  Set<String> _objectiveCacheQuestIds = const {};

  /// Guards against overlapping objective-cache rebuilds (and stops a
  /// persistently-failing course from rebuilding on every single sync).
  bool _objectiveCacheRebuilding = false;
  bool _objectiveCacheRebuildQueued = false;

  /// When the last objective-cache rebuild completed — the empty-cache
  /// self-heal retry waits [kEmptyObjectiveCacheRetryCooldown] from here, so a
  /// learner whose joined courses all fail to resolve doesn't refetch (and
  /// re-log) on every rate-limited sync (#8083).
  DateTime? _lastObjectiveCacheRebuildAt;

  /// The scope [_scopedCourseOutline] was resolved for, so a re-scope to the
  /// same course doesn't re-fetch and a re-scope away clears it. A scope, not
  /// a plan id: two previewed courses built from one plan show their own
  /// lists (client#9848).
  CourseMapContext? _scopedCourseOutlineScope;

  /// The viewed course's outline when the map is scoped to a course the learner
  /// has NOT joined: a course-scoped map ranks toward that course's next Mission
  /// even before joining (Will's decision). Null on the world view or when the
  /// scoped course is already a joined course (its outline is in the cache).
  CourseLoOutline? _scopedCourseOutline;

  /// Activity ids with a recently-pinged open session (best-effort, scanned from
  /// joined course-space messages). Folded into [_signals], and read off the
  /// map by the course page's Mission stars, which bell a Mission whose
  /// pinged session the Mission-scoped map doesn't show. Reset to empty when
  /// the map's pins manager is disposed.
  static final ValueNotifier<Set<String>> pingedActivityIds = ValueNotifier(
    const {},
  );

  /// Paces the coursemate-session discovery reads so the two triggers (sync
  /// ticks, and camera settles while panning) don't re-poll the server on every
  /// event: 3s keeps the matrix's live facts feeling current while scrolling
  /// without multiplying the preview reads. Trailing, so the last trigger of a
  /// burst always gets its run — the tick a coursemate's session-filled event
  /// produces must never be the one thrown away (#8735).
  final _discoveryThrottle = TrailingThrottle(const Duration(seconds: 3));

  /// Room id → the joined-member count its member list was last filled at, so
  /// [loadSessionParticipants] sweeps a room once rather than on every sync
  /// tick. A *changed* count re-qualifies it: sync merges the room summary even
  /// for the partial rooms whose member events it skips, so a count that no
  /// longer matches means someone joined or left since the fill. An unchanged
  /// count never re-triggers, so a room the server reports inconsistently can't
  /// put the sweep in a loop.
  final Map<String, int?> _participantsLoadedAtCount = {};

  /// Guards against overlapping member-refill sweeps.
  bool _loadingParticipants = false;

  /// Epoch ms of the last member-refill sweep. A filled room is skipped by
  /// [_participantsLoadedAtCount], so this only paces retries of rooms the
  /// sweep failed to fill and the drain of a long backlog.
  int _lastParticipantLoadMs = 0;

  /// Rooms filled per sweep. Most fills resolve from the local database with no
  /// network at all, but a learner with a long activity history shouldn't do
  /// them all at once; the sync listener drains the remainder.
  static const int _participantLoadBatch = 25;

  /// Course members available to fill activity roles in the currently
  /// course-scoped map (the start page's invite math via
  /// [CoursePlanRoomExtension.availableActivityParticipants]), or null on the
  /// world map / an unjoined course. Drives dimming of `available` pins whose
  /// role count exceeds it; course-only, so cleared when leaving course scope.
  int? _courseAvailableParticipants;

  Map<String, PinSignals> get signals => _signals;

  int? get courseAvailableParticipants => _courseAvailableParticipants;

  ProgressionResolution get progression => _progression;

  /// The Mission [scope]'s map shows ([CourseMapContext.selectedMissionIn]):
  /// read from the course's progress, else from its outline. A course in
  /// another language than the learner's resolves no progress, so its
  /// outline is looked up by room id in every language (#9784).
  String? selectedMissionFor(CourseMapContext scope) {
    final courseId = scope.spaceId;
    final course = courseId == null ? null : _client?.getRoomById(courseId);
    return scope.selectedMissionIn(
      _progression.forCourse(courseId),
      outline: _objectiveCache.outlines
          .where((outline) => outline.courseId == courseId)
          .firstOrNull,
      savedCompleted: course == null
          ? null
          : _client?.savedCompletedCanDos(course),
    );
  }

  /// Resolve a [MapFocus] to a map coordinate, or null if not resolvable yet.
  /// Exhaustive over the sealed [MapFocus]: adding a focus kind makes this a
  /// compile error until its arm is added — that is the extension seam.
  LatLng? focusPoint(MapFocus? focus) {
    switch (focus) {
      case null:
        return null;
      case ActivityFocus(:final activityId):
        for (final card in _pins) {
          if (card.activityId == activityId) return card.point;
        }
        return null;
    }
  }

  List<LatLng> get focusPoints =>
      _pins.map((c) => c.point).whereType<LatLng>().toList();

  List<QuestActivityCard> filteredPins(
    bool Function(QuestActivityCard) filter,
  ) => _pins.where(filter).toList();

  /// The activities the learner has finished
  /// ([QuestsClientExtension.finishedActivityIds]) — every completed stamp
  /// the map draws, whether or not its pin made the tier budget.
  Set<String> get savedActivityIds => _savedActivityIds;

  /// Whether [card] wears the completed stamp: the learner has finished it
  /// ([savedActivityIds]). A set lookup, never a rooms rescan.
  ActivityStarLevel starLevelOf(QuestActivityCard card) =>
      switch (card.activityMode.completionMark) {
        CompletionMark.stamp when _savedActivityIds.contains(card.activityId) =>
          ActivityStarLevel.star,
        CompletionMark.stamp ||
        CompletionMark.xpBadge => ActivityStarLevel.none,
      };

  /// The activity's resolved display [ActivityPinState]: a live-session state
  /// (from [_signals]) wins the colour, else a saved session layers in
  /// `inProgress`, else the plain `available` default. The single source shared
  /// by the Status filter ([WorldMapFilterState.include]) and the pin renderer
  /// so the two can never drift (world-map.instructions.md, "Pin state").
  ActivityPinState displayStateOf(QuestActivityCard card) {
    final live = _signals[card.activityId]?.state;
    if (live != null) return live;
    return starLevelOf(card) == ActivityStarLevel.none
        ? ActivityPinState.available
        : ActivityPinState.inProgress;
  }

  /// The learner's total XP from [activityId]'s sessions in their current
  /// language, once they have finished it — what a played card's coin shows
  /// (#9559). Null before then: a session still running adds to its
  /// Missions, and the map shows no XP for it until it is saved.
  int? activityXpEarned(String activityId) =>
      _savedActivityIds.contains(activityId) ? _xpByActivity[activityId] : null;

  /// Every played activity's XP at once, for the world view's city dots.
  Map<String, int> get xpByActivity => _xpByActivity;

  /// Activity ids the learner has earned at least one goal in — the trail the
  /// ranking reserves slots for (world-map.instructions.md, "Goal Progress").
  Set<String> get progressedActivityIds => {
    for (final e in _creditedStars.entries)
      if (e.value > 0) e.key,
  };

  void resetScopedCourseOutline() {
    if (_scopedCourseOutline != null || _scopedCourseOutlineScope != null) {
      _scopedCourseOutline = null;
      _scopedCourseOutlineScope = null;
      resolveProgression();
    }
  }

  /// Refresh [courseAvailableParticipants] from the scoped joined [courseRoom]
  /// (the count that dims `available` pins the learner can't yet start).
  Future<void> loadCourseAvailableParticipants(Room courseRoom) async {
    _courseAvailableParticipants = await courseRoom
        .availableActivityParticipants();
  }

  /// Clear the participant count (world map, or an unjoined course) so no pins dim.
  void clearCourseAvailableParticipants() {
    _courseAvailableParticipants = null;
  }

  /// Best-effort pinged detection: scan joined course spaces' recent messages
  /// for the host's recruit ping (carries `pangea.activity.id`), within a day.
  /// A ping leaves no persistent room state, so this proxy is intentionally
  /// approximate — its efficacy is worth watching (world-map.instructions.md).
  ///
  /// Reads the spaces through [ActivitySessionDiscovery.joinedCourseSpaces],
  /// which snapshots `client.rooms` — load-bearing here, not just DRY (#8361,
  /// CLIENT-DBW). The SDK mutates `client.rooms` IN PLACE from its sync handler
  /// (`rooms.insert` on a join, `rooms.removeAt` on a leave), and this loop
  /// awaits a timeline per space, so a lazy `where` view over that list threw
  /// `Concurrent modification during iteration` when a course arrived or left
  /// mid-scan — aborting the pass and stranding pinged pins stale until the
  /// next clean one. The room list moving is correct SDK behaviour the map
  /// can't block, so the scan reads a snapshot and picks up a course that
  /// joined mid-pass on the next sync tick (which that join itself produces).
  /// Returns whether the pinged set changed. It derives no signals itself: the
  /// scan awaits a timeline per course, and the map may have re-scoped
  /// meanwhile, so the caller re-derives against the scope current then
  /// ([recomputeProgress], #9026).
  Future<bool> recomputePinged(Client client) async {
    final pinged = <String>{};
    final cutoff = DateTime.now().subtract(const Duration(hours: 24));

    for (final space in client.joinedCourseRooms) {
      try {
        final timeline = await space.getTimeline();
        for (final e in timeline.events) {
          if (!e.originServerTs.isAfter(cutoff)) continue;
          // Own pings recruit others, never their sender (#8610).
          if (e.senderId == client.userID) continue;
          final id = e.content['pangea.activity.id'];
          if (id is String && id.isNotEmpty) pinged.add(id);
        }
        timeline.cancelSubscriptions();
      } catch (e, s) {
        // A space whose timeline won't load just contributes no pings. The
        // scan reruns on every sync, so one report per space and error type.
        ErrorHandler.logErrorOnce(
          key: 'world-map-pinged-timeline:${space.id}:${e.runtimeType}',
          e: e,
          s: s,
          data: {'roomId': space.id},
        );
      }
    }

    final current = pingedActivityIds.value;
    if (pinged.length == current.length && pinged.containsAll(current)) {
      return false;
    }
    pingedActivityIds.value = pinged;
    return true;
  }

  /// Whether [room] earns a member refill this sweep — the Matrix-reading shell
  /// over [needsParticipantRefill].
  bool _needsParticipantRefill(Room room) => needsParticipantRefill(
    everFilled: _participantsLoadedAtCount.containsKey(room.id),
    filledAtJoinedCount: _participantsLoadedAtCount[room.id],
    joinedCount: room.summary.mJoinedMemberCount,
    hasUnresolvedSeats: room.hasUnresolvedSeats,
  );

  /// Refill the member lists behind the map's seat math and participant rows.
  ///
  /// `m.room.member` events never ride the SDK's preloaded-state path (they
  /// live in their own store and return to room state only through
  /// [Room.requestParticipants]), so at startup `Room.getParticipants()` is
  /// empty for every session room the learner hasn't opened this session. That
  /// left large cards rendering on guesses (#8045): the avatar row read empty,
  /// and [Room.assignedRoles] scored every seat on the "unknown membership =
  /// still occupied" fallback ([roleHolderVacated]) rather than on evidence —
  /// so the pending/active split and the seat row were both decided without the
  /// facts they are supposed to read.
  ///
  /// Cheap by construction: [Room.requestParticipants] refills from the local
  /// database first and reaches the network only when that is still short of
  /// the room's summary counts, and a room is swept once until its member count
  /// moves ([_needsParticipantRefill]). Returns true when it filled anything,
  /// so the caller re-derives signals.
  Future<bool> loadSessionParticipants(Client client) async {
    if (_loadingParticipants) return false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastParticipantLoadMs < 3000) return false;

    final pending = client.rooms
        .where(
          (r) =>
              r.membership == Membership.join &&
              r.activityId != null &&
              // A finished session produces no live pin state and renders no
              // participant row, so its seats never reach the screen.
              !r.hasCompletedRole &&
              _needsParticipantRefill(r),
        )
        .take(_participantLoadBatch)
        .toList();
    if (pending.isEmpty) return false;

    _loadingParticipants = true;
    _lastParticipantLoadMs = nowMs;
    var filled = false;
    try {
      for (final room in pending) {
        // The map outlives sign-out, and so can a sweep it started: the rooms
        // after a sign-out would each send a request with no access token
        // (CLIENT-F0R, CLIENT-DVN). A signed-out account has no seats to fill.
        if (!client.isLogged()) break;
        try {
          // `cache: true` is load-bearing: it defaults to `encrypted`, and
          // without it the SDK returns the members without writing them into
          // room state — leaving `getParticipants()`, which the seat math and
          // the avatar row actually read, exactly as empty as before.
          await room.requestParticipants(
            const [Membership.join, Membership.invite, Membership.knock],
            false,
            true,
          );
          _participantsLoadedAtCount[room.id] = room.summary.mJoinedMemberCount;
          filled = true;
        } catch (e, s) {
          // silent-ok: sign-out landed while this room's members were loading,
          // so the request went out with no token; nothing in code can fix it.
          if (!client.isLogged()) break;
          // A room that won't load its members keeps the fallback seats it
          // already had; the throttle above paces the retry.
          ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
        }
      }
    } finally {
      _loadingParticipants = false;
    }
    return filled;
  }

  /// Discover open sessions the learner is not yet in — BOTH reads of
  /// world-map.instructions.md ("Open sessions"):
  ///
  ///  * **coursemate sessions** — one batched read of the joined course spaces
  ///    against the space-scoped activity_session_previews module, which
  ///    returns previews for only their activity-session children, complete
  ///    regardless of how many rooms a course holds (#7982); these rooms are
  ///    not in `client.rooms`, so the server is the only way the map sees them;
  ///  * **invited sessions** — session rooms the learner was invited to
  ///    (any course, or none): they ARE in `client.rooms`, but the invite's
  ///    stripped state carries no `pangea.activity_roles`, so seats read from
  ///    local state are phantoms (#7488) — only a preview is accurate. The
  ///    space-scoped module can't see them, so they keep the per-room
  ///    room_preview read.
  ///
  /// The previews land in [DiscoveredSessionsCache]; [discoveredSessionFacts]
  /// turns the still-open ones into joinable facts at each signal recompute.
  /// Best-effort, networked, and throttled — triggered off sync ticks AND
  /// camera settles (panning to a new viewport should rank against current
  /// live facts, not wait for a sync).
  Future<void> discoverCoursemateSessions(Client client) {
    // Not synced yet — retry on the next trigger without spending the throttle.
    if (client.joinedCourseRooms.isEmpty &&
        client.invitedActivitySessionRoomIds.isEmpty) {
      return Future.value();
    }
    return _discoveryThrottle.run(() => _discoverCoursemateSessions(client));
  }

  Future<void> _discoverCoursemateSessions(Client client) async {
    final invitedSessionIds = client.invitedActivitySessionRoomIds;
    try {
      final courseSpaceIds = client.joinedCourseRooms.map((r) => r.id).toList();
      // The two reads fail independently — a module error must not cost this
      // cycle's invited previews (nor vice versa). A FAILED course read leaves
      // [courseSessions] null so the clear branch below is skipped: only a
      // successful read that finds nothing may drop last-known facts.
      Map<String, RoomSummaryResponse>? courseSessions;
      Map<String, RoomSummaryResponse> invitedPreviews = const {};
      await Future.wait([
        () async {
          if (courseSpaceIds.isEmpty) {
            courseSessions = const {};
            return;
          }
          try {
            // Live sessions only: the map derives joinable facts and
            // nothing else from this read, and finished sessions (with their
            // summaries) made it megabytes on every pass.
            courseSessions = await client.loadActivitySessionPreviews(
              courseSpaceIds,
              live: true,
              l1Code: null,
            );
          } catch (e, s) {
            ErrorHandler.logError(e: e, s: s, data: const {});
          }
        }(),
        () async {
          if (invitedSessionIds.isEmpty) return;
          try {
            invitedPreviews = await client.loadRoomSummaries(
              invitedSessionIds.toList(),
              l1Code: null,
            );
          } catch (e, s) {
            ErrorHandler.logError(e: e, s: s, data: const {});
          }
        }(),
      ]);
      // Rooms the learner is already in flow through the client.rooms path, so
      // drop those from the module's course-wide result.
      final summaries = client.openToInvitees({
        for (final entry in (courseSessions ?? const {}).entries)
          if (client.getRoomById(entry.key)?.membership != Membership.join)
            entry.key: entry.value,
        ...invitedPreviews,
      });

      if (summaries.isEmpty) {
        if (courseSessions == null) return; // failed read — keep stale previews
        // No session rooms left in any joined course → drop stale previews so a
        // card whose open session vanished stops reading it as Open, and no pin
        // derives a joinable fact from it.
        DiscoveredSessionsCache.instance.clear();
        return;
      }

      // Group every previewed session by activity id: the activity start page
      // reuses this fetch instead of round-tripping again, and the signal
      // recompute derives the joinable facts from it ([discoveredSessionFacts]).
      // The open-to-join gate is deliberately NOT evaluated here — a thin-ref
      // preview's seat count only resolves once its plan hydrates, after this
      // pass, so a verdict taken now would go stale (#8895). See
      // DiscoveredSessionsCache.
      final byActivity = <String, Map<String, RoomSummaryResponse>>{};
      for (final entry in summaries.entries) {
        final activityId = entry.value.activityId;
        if (activityId == null) continue; // not an activity session
        (byActivity[activityId] ??= {})[entry.key] = entry.value;
      }
      DiscoveredSessionsCache.instance.replaceAll(byActivity);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: const {});
    }
  }

  /// The Matrix-reading shell over [discoveredSessionFacts]: re-gates the
  /// cached previews on every signal derivation, so a plan hydrating (or the
  /// start page rewriting the previews) re-colours their pins (#8895).
  List<ActivitySessionFacts> _discoveredSessionFacts(
    Client client,
    Room? course,
  ) => discoveredSessionFacts(
    DiscoveredSessionsCache.instance.byActivityId,
    isJoined: (roomId) =>
        client.getRoomById(roomId)?.membership == Membership.join,
    nowMs: DateTime.now().millisecondsSinceEpoch,
    listedRoomIds: course?.spaceChildIds,
  );

  /// [course] is the joined course space a course-scoped map is showing, so a
  /// discovered session colours a pin only where that course lists it (#9026);
  /// null on the world map.
  void recomputeProgress(Client client, {Room? course}) {
    final signals = client.deriveActivitySignals(
      pingedActivityIds: pingedActivityIds.value,
      extraFacts: _discoveredSessionFacts(client, course),
    );
    final userStars = client.userStarsByActivity;
    // Mission meters fill with XP; the shared cache keeps the learner's XP
    // current, and the map re-resolves when it changes.
    MissionXpCache.instance.ensureWired();

    final withDiscussions = {...signals};
    for (final MapEntry(key: id, value: standing)
        in client.discussionStandingsIn(course?.id).entries) {
      final state = DiscussionCard.stateOf(standing);
      if (state == null) continue;
      withDiscussions[id] = PinSignals(
        state: state,
        completionFraction: signals[id]?.completionFraction ?? 0,
        pinged: signals[id]?.pinged ?? false,
      );
    }
    _signals = withDiscussions;
    _userStars = userStars;
    _client = client;
    _xpByActivity = client.userXpByActivity(
      MissionXpCache.instance.creditedXpByRoom,
    );
    _savedActivityIds = client.finishedActivityIds;
    resolveProgression();
  }

  /// The client last read, whose progress [resolveProgression] resolves. Null
  /// until the first [recomputeProgress] or [rebuildObjectiveCache], which
  /// resolve once they have it.
  Client? _client;

  /// Re-resolve the cached [_progression] from the objective cache's outlines
  /// (+ any course-scoped outline) and the learner's current XP.
  /// Called where the inputs change — XP and goals on room sync, the objective
  /// cache on course join/leave, and a course re-scope — never per frame.
  void resolveProgression() {
    _creditedStars = _objectiveCache.creditedStars(
      _userStars,
      extraOutlines: _scopedCourseOutline == null
          ? const []
          : [_scopedCourseOutline!],
    );
    final client = _client;
    if (client == null) return;
    _progression = client.progressionOver(
      _objectiveCache.outlines,
      viewed: [?_scopedCourseOutline],
    );
    // One shared answer (quests.instructions.md): the course panel and the
    // analytics bar read what the map resolved, and the map resolves first in
    // a session, so the star count is live before any course page opens.
    // Only once the outlines it resolves from are in: before that the
    // resolution is empty, and publishing it would read as zero stars
    // (#9559). A learner with no joined course publishes their real zero.
    if (_objectiveCache.ids.isNotEmpty ||
        (_objectiveCacheBuilt && client.joinedCourseRooms.isEmpty)) {
      QuestObjectivesLoader.publishProgression(_progression);
    }
  }

  /// Rebuild the joined-course outlines (a few quest reads), reading each
  /// course's teacher override for the stars-to-unlock threshold, then re-rank.
  /// Guarded so overlapping syncs don't stack rebuilds. A course whose outline
  /// fails to resolve is logged (not silently dropped): an empty cache means no
  /// relevance banding and a fail-open gate, which is otherwise invisible.
  /// Logged once per course per session — the self-heal retry re-attempts the
  /// same failing course for as long as the map is open, and each repeat
  /// carries no new signal (#8083).
  /// A call during a rebuild does nothing, unless [queue] asks for one more
  /// after it: a learner's retry must not be lost to a rebuild that may
  /// already have failed to read their course (client#9828).
  Future<void> rebuildObjectiveCache(
    Client client, {
    bool queue = false,
  }) async {
    if (_objectiveCacheRebuilding) {
      if (queue) _objectiveCacheRebuildQueued = true;
      return;
    }
    _objectiveCacheRebuilding = true;
    _client = client;
    try {
      final rooms = client.joinedCourseRooms;
      // Read before the rebuild, which reads each course's list at this same
      // moment: a list that moves while the outlines are being read, as one
      // can on a course just joined, must still count as changed, or the
      // outlines built from the older list are kept (#9932).
      final copyRevisions = {
        for (final r in rooms) r.id: r.courseListRules.revision,
      };
      await _objectiveCache.rebuildFromJoinedCourses(
        client,
        onError: reportCourseOutlineFailure,
      );
      _objectiveCacheRoomIds = rooms.map((r) => r.id).toSet();
      _objectiveCacheCopyRevisions = copyRevisions;
      _objectiveCacheQuestIds = rooms.map((r) => r.coursePlan!.uuid).toSet();
      _objectiveCacheBuilt = true;
      resolveProgression(); // re-resolve the band with the loaded outlines
    } finally {
      _objectiveCacheRebuilding = false;
      _lastObjectiveCacheRebuildAt = DateTime.now();
    }
    if (_objectiveCacheRebuildQueued) {
      _objectiveCacheRebuildQueued = false;
      await rebuildObjectiveCache(client);
    }
  }

  /// Rebuild the objective cache when the joined-course set has changed since the
  /// last build, or when it resolved nothing while courses exist (the rooms or
  /// their outlines weren't ready at the initial build, or a read transiently
  /// failed). Idempotent for an unchanged, already-populated set, so it's safe on
  /// every sync; the in-flight guard keeps overlapping rebuilds from stacking,
  /// the empty-cache retry is paced by [kEmptyObjectiveCacheRetryCooldown] so a
  /// persistently-failing course isn't refetched on every sync, and it
  /// self-heals once the data is fixed (which is why [QuestRepo.outline] must
  /// never cache errors — see its cache doc, #8083).
  bool shouldRebuildObjectiveCache(Client client) {
    // Room ids, not quest uuids: joining a second room of an already-joined
    // quest must register as a change (#8087).
    final roomIds = client.joinedCourseRooms.map((r) => r.id).toSet();

    final setChanged =
        roomIds.length != _objectiveCacheRoomIds.length ||
        !roomIds.containsAll(_objectiveCacheRoomIds) ||
        client.joinedCourseRooms.any(
          (r) =>
              _objectiveCacheCopyRevisions[r.id] != r.courseListRules.revision,
        );

    return shouldRebuildObjectiveCacheNow(
      rebuilding: _objectiveCacheRebuilding,
      setChanged: setChanged,
      emptyButHasCourses: _objectiveCache.ids.isEmpty && roomIds.isNotEmpty,
      lastRebuildAt: _lastObjectiveCacheRebuildAt,
      now: DateTime.now(),
    );
  }

  /// Resolve the viewed course's outline for a course-scoped map so the band
  /// ranks toward that course's next Mission even before the learner joins it
  /// (Will's decision). Skipped when the course is already a joined course (its
  /// outline is in the objective cache) or already resolved for this scope.
  /// [rules] is the course's own list: a previewed course's, from its
  /// room preview; none for a plan picked in "Start my own". [courseRoomId] is
  /// the course's room when the learner is in it but the joined-course cache is
  /// not built yet, so this shares the course page's read.
  Future<void> ensureScopedCourseOutline(
    CourseMapContext scope, {
    String? courseRoomId,
    CourseListRules rules = CourseListRules.none,
  }) async {
    if (_scopedCourseOutlineScope == scope) return;
    _scopedCourseOutlineScope = scope;
    _scopedCourseOutline = null;
    final coursePlanId = scope.coursePlanId;
    // A preview reads its own list even when a joined course uses its plan.
    if (scope is! CoursePreviewMapContext &&
        _objectiveCacheQuestIds.contains(coursePlanId)) {
      resolveProgression(); // joined: the cache already carries it
      return;
    }
    try {
      // Not joined: the course's own list from its preview, else (no course)
      // the shared quest with the plan's selections.
      final outline = (await QuestRepo.outline(
        coursePlanId,
        courseRoomId: courseRoomId,
        courseLoIds: rules.missions?.allLoIds ?? const {},
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      )).result?.forRules(rules).toCourseLoOutline();
      // A re-scope may have raced ahead; only apply if still the active scope.
      if (_scopedCourseOutlineScope != scope) return;
      _scopedCourseOutline = outline;
    } catch (e, s) {
      // Fail soft: the band falls back to the joined-quest resolution. The
      // outline read reports its own failures and returns a result, so what
      // lands here is a bug resolving the outline, which nothing else reports.
      ErrorHandler.logErrorOnce(
        key: 'world-map-scoped-outline:$coursePlanId:${e.runtimeType}',
        e: e,
        s: s,
        data: {'coursePlanId': coursePlanId, 'courseRoomId': courseRoomId},
      );
    }
    resolveProgression();
  }

  /// The course Can-Do list revision the course-scoped pins were filtered
  /// with (0 = none) — the world map re-loads them when it moves.
  int get courseScopedCopyRevision => _courseScopedCopyRevision;
  int _courseScopedCopyRevision = 0;

  /// False when the learner moved on before the read finished, and the pins
  /// were left alone.
  Future<bool> loadCourseScopedPins(
    String courseId, {
    CourseListRules rules = CourseListRules.none,
    String? courseRoomId,
  }) async {
    _translationReread?.cancel();
    final load = _courseLoad = Object();
    _courseScopedCopyRevision = rules.revision;
    // The outline the course page reads, so the two share one read.
    // [courseRoomId] admits the quest owner's private activities when this
    // learner is a joined member of the course.
    final outlineResult = await QuestRepo.outline(
      courseId,
      courseRoomId: courseRoomId,
      courseLoIds: rules.missions?.allLoIds ?? const {},
      copyRevision: rules.revision,
      activityIds: rules.activityIds,
    );
    if (!identical(_courseLoad, load)) return false;
    final outline = outlineResult.result;
    if (outline == null) {
      // A rate-limit pause means we never asked (#8360), so the course is not
      // known to be empty — hold the pins we have instead of blanking the map
      // for the length of the pause. Any real failure still empties it.
      if (outlineResult.error is RateLimitedException) return true;
      _pins = [];
      return true;
    }

    _pins = _coursePins(outline, rules);
    _translationReread = PendingTranslationReread<QuestOutline>(
      read: () => QuestRepo.rereadOutline(
        courseId,
        courseRoomId: courseRoomId,
        courseLoIds: rules.missions?.allLoIds ?? const {},
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      ),
      pendingCount: (outline) => outline.translationsPending,
      onRead: (outline) => _showReread(_coursePins(outline, rules)),
      isShowing: isMapShowing,
    )..follow(outline);
    return true;
  }

  /// The course's own list: its copy's per-Mission activities, none when it
  /// has no list it can read, else (no course) the plan's selections, as on
  /// the course page. The WORLD-scoped map is deliberately never filtered.
  /// Restricted over the whole listing, then the unplaced dropped, so the
  /// course map agrees with the course page on what a Can-Do shows.
  static List<QuestActivityCard> _coursePins(
    QuestOutline outline,
    CourseListRules rules,
  ) => restrictCardsForCourse(
    outline.listedCards,
    rules,
    selections: outline.quest.activitySelections,
    listedLoIds: outline.quest.learningObjectiveIds.toSet(),
  ).where((card) => card.point != null).toList();

  /// Whether [card], drawn with [plan]'s text once that has loaded, shows the
  /// original while its translation is on its way. The plan can be translated
  /// before the listing is, and nothing is on its way once the re-reads stop.
  bool isTranslating(QuestActivityCard card, ActivityPlanModel? plan) =>
      card.translationPending &&
      (_translationReread?.isActive ?? false) &&
      (plan == null || plan.title == card.title);

  void _showReread(List<QuestActivityCard> pins) {
    _pins = pins;
    onPinsReread?.call();
  }

  /// The full plan a large card draws, loading it when it is not in memory.
  ///
  /// The card shows the plan's title over the listing's, so a plan that does
  /// not match a listing that is no longer being translated may still hold the
  /// original text, and is read again. Asked on every rebuild, so it does not
  /// matter whether the plan or the listing arrived first; the repo limits the
  /// second read to once per activity per session.
  static ActivityPlanModel? largeCardPlan(QuestActivityCard card) {
    final plans = ActivityPlanRepo.instance;
    final plan = plans.cachedPlan(card.activityId);
    plans.ensure(
      card.activityId,
      revalidate:
          plan != null && !card.translationPending && plan.title != card.title,
    );
    return plan;
  }

  Future<void> loadWorldScopedPins({
    required LatLngBounds bounds,
    String? l2,
    String? l1,
  }) async {
    // A course's re-read ends here. The last viewport's runs on until this
    // one answers, since its pins stay if this read fails.
    if (_courseLoad != null) _translationReread?.cancel();
    _courseLoad = null;
    final load = ++_worldLoads;
    final pins = (await ActivityMapRepo.bboxPins(
      bounds: bounds,
      l2: l2,
      l1: l1,
    )).result;
    // An error is "no fresh answer for this viewport", never "no activities
    // here" — the read was suppressed by the rate-limit pause (#8360) or it
    // failed (#8473). Keep the pins already on the map either way: blanking it
    // on a transient network blip is worse than holding the last good
    // viewport, and the next camera settle refetches. Only a successful empty
    // list means the viewport is genuinely empty, and that still clears.
    if (pins == null || _courseLoad != null) return;
    // A slow answer for a viewport the learner has since moved on from must
    // not replace the newer one, nor keep being read again.
    if (load < _worldLoadShown) return;
    _worldLoadShown = load;
    _pins = _worldPins(pins);
    _translationReread?.cancel();
    _translationReread = PendingTranslationReread<List<QuestActivityCard>>(
      read: () => ActivityMapRepo.bboxPins(bounds: bounds, l2: l2, l1: l1),
      pendingCount: (pins) =>
          pins.where((pin) => pin.translationPending).length,
      onRead: (pins) => _showReread(_worldPins(pins)),
      isShowing: isMapShowing,
    )..follow(pins);
  }

  /// A discussion is a course's activity: it shows on a course's map, never
  /// the world map. The bbox read leaves discussions out too; this keeps the
  /// rule if an older server sends one.
  static List<QuestActivityCard> _worldPins(List<QuestActivityCard> pins) => [
    for (final pin in pins)
      if (pin.activityMode != ActivityMode.discussion) pin,
  ];
}
