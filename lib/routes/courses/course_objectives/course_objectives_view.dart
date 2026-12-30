import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/course_plan_return.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_reload_requests.dart';
import 'package:fluffychat/features/quests/mission_due_date.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/start_practice.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_live_state_room_extension.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objective_stars.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/empty_course_plan_view.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section.dart';
import 'package:fluffychat/routes/courses/course_objectives/suggested_activities.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The Activities / Course-plan tab of a selected course (world_v2): the
/// course's learning objectives, each with the activities that satisfy it.
/// Objectives are the unlockable unit; activities are interchangeable
/// options. Objectives have no icons yet — a placeholder stands in.
/// Tapping an activity opens it as a first-class world object (`/<uuid>`).
class CourseObjectivesList extends StatefulWidget {
  /// The course room, when shown inside a JOINED course (the card's Course Plan
  /// tab). Null in a PREVIEW of an unjoined plan (SelectedCourse), where
  /// [questId] is supplied directly and there is no completion / in-room
  /// activity context.
  final Room? room;

  /// The v3 quest id whose outline to render. Defaults to the room's
  /// `coursePlan.uuid` when [room] is given; required when [room] is null.
  final String? questId;

  /// Shrink-wrap the objective list instead of filling/scrolling its own
  /// viewport. Set true when embedded inside another scroll view (the
  /// SelectedCourse / preview pages place this inside an outer `ListView`);
  /// leave false when given a bounded slot (the card's Course Plan tab uses an
  /// `Expanded`).
  final bool shrinkWrap;

  /// Render the course page's Activities row instead of the plan:
  /// one Mission-less carousel of the plan's activities ranked by the world
  /// map's Priority matrix (#8741). The full, Mission-by-Mission plan is its
  /// "See all" subpage. See quests.instructions.md.
  final bool suggestedOnly;

  /// With [suggestedOnly], the Mission whose row to draw — the one the
  /// learner picked from the stars; null draws the current Mission's.
  final String? missionId;

  /// With [suggestedOnly], the inset of whatever holds the list, which the
  /// activity row's cards scroll out into ([ActivityCarousel.edgeBleed]).
  final double rowEdgeBleed;

  /// Mission headers collapse/expand their carousels (the full course plan
  /// subpage, #8357). Off in previews and the Activities row.
  final bool collapsibleMissions;

  /// Display-only: activity cards don't open their plan pages on tap — the
  /// course PREVIEW (#7826), where nothing can be joined or started yet.
  final bool readOnly;

  final QuestObjectivesLoader objectivesProvider;

  const CourseObjectivesList({
    required this.objectivesProvider,
    this.room,
    this.questId,
    this.shrinkWrap = false,
    this.suggestedOnly = false,
    this.missionId,
    this.rowEdgeBleed = ActivityCarousel.defaultEdgeBleed,
    this.collapsibleMissions = false,
    this.readOnly = false,
    super.key,
  });

  @override
  State<CourseObjectivesList> createState() => _CourseObjectivesListState();
}

class _CourseObjectivesListState extends State<CourseObjectivesList> {
  final ScrollController _scrollController = ScrollController();

  /// Course members available to fill activity roles (the start page's invite
  /// math), or null until first loaded. Course-wide (not per-activity), so it's
  /// fetched once then refreshed on room sync; drives dimming of activities that
  /// need more people.
  int? _availableParticipants;
  StreamSubscription? _availableParticipantsSub;

  /// Attached to the ObjectiveSection holding the pinged activity, so the
  /// floating ping-bar can tell whether it's on screen and scroll to it.
  final GlobalKey _pingedSectionKey = GlobalKey();

  /// The activity the learner just backed out of to this full plan, taken
  /// once on mount ([CoursePlanReturn]); its Mission is scrolled into view
  /// once, as soon as the plan loads.
  String? _returnActivityId;
  bool _returnScrollScheduled = false;

  /// Attached to the ObjectiveSection holding [_returnActivityId] — unless
  /// that is also the pinged section, which already wears [_pingedSectionKey].
  final GlobalKey _returnSectionKey = GlobalKey();

  /// The pinged activity whose section has been in view — its ping-bar hides
  /// and never comes back this visit. Per-activity, so a NEW ping landing
  /// while the plan is open gets its own bar (#8319).
  String? _seenPingedActivityId;

  bool get _pingedSectionSeen => _seenPingedActivityId == _pingedActivityId;

  /// Missions the learner folded, by id. Held here rather than in each
  /// [ObjectiveSection] because the list builds lazily and disposes sections
  /// scrolled out of view (#9248).
  final Set<String> _collapsedMissionIds = {};

  void _toggleMissionCollapsed(String missionId) => setState(() {
    if (!_collapsedMissionIds.remove(missionId)) {
      _collapsedMissionIds.add(missionId);
    }
  });

  /// This list is the course card's full course plan — the one surface an
  /// activity's back arrow returns to (routing.instructions.md).
  bool get _isFullCoursePlan =>
      widget.room != null && !widget.suggestedOnly && !widget.readOnly;

  @override
  void initState() {
    super.initState();
    final room = widget.room;
    if (_isFullCoursePlan && room != null) {
      _returnActivityId = CoursePlanReturn.take(room.id);
    }
    _loadAvailableParticipants();
    // The course page stashes the ping asynchronously (it reads the timeline),
    // usually after this list first builds — rebuild when it lands.
    CoursePingBadgeCache.instance.addListener(_onLiveStateSourcesChanged);
    _scrollController.addListener(_checkPingedSectionSeen);
    _registerTutorialLaunchers();
    _maybeStartOrientation();
    // Once more when the profile lands, in case it loads after every other hook
    // has had its turn — and when the veteran backfill resolves, which may have
    // just marked the welcome seen.
    MatrixState.pangeaController.userController.initCompleter.future.then(
      (_) => _maybeStartOrientation(),
    );
    TutorialSeenBackfill.instance.ensureResolved().then(
      (_) => _maybeStartOrientation(),
    );
    // Open state is read off the map's discovery cache, which discovery updates
    // out-of-band (async, throttled). Rebuild the instant it changes — a session
    // discovered or removed — so a card turns Open / back to plain live, not only
    // on the next room-update sync or a tab re-entry.
    DiscoveredSessionsCache.instance.addListener(_onLiveStateSourcesChanged);
    // Ongoing state ([activeActivityRoomId]) and the dimming count both derive
    // from Matrix room state, so also refresh on room sync (rate-limited). A
    // coursemate opening a session doesn't change our member count, so the
    // rebuild must NOT hinge on it — rebuild every tick (matches the map).
    final client = widget.room?.client;
    if (client != null) {
      _availableParticipantsSub = client.onSync.stream
          .where((s) => s.hasRoomUpdate)
          .rateLimit(const Duration(seconds: 2))
          .listen((_) {
            if (!mounted) return;
            setState(() {});
            // setStates again only if the count actually changed.
            _loadAvailableParticipants();
          });
    }
  }

  @override
  void dispose() {
    DiscoveredSessionsCache.instance.removeListener(_onLiveStateSourcesChanged);
    CoursePingBadgeCache.instance.removeListener(_onLiveStateSourcesChanged);
    _availableParticipantsSub?.cancel();
    _scrollController.dispose();
    if (_hostsTutorial) {
      _tutorials
        ..unregisterLauncher(TutorialEnum.welcome, _launchWelcomeTutorial)
        ..unregisterLauncher(TutorialEnum.coursePlan, _launchCoursePlanTutorial)
        // Nothing can show the remaining steps once this list is gone. Progress
        // is persisted, so the next visit resumes where this one left off.
        ..releaseSequence(TutorialSequences.courseOrientationSequence);
    }
    super.dispose();
  }

  // Orientation tutorials — the greeting, then the course plan.
  // Design: tutorials.instructions.md

  TutorialOverlayController get _tutorials =>
      MatrixState.tutorialOverlayController;

  /// At most one pending check, so the rebuild-heavy live-state listeners cost
  /// one callback rather than one per notification.
  bool _orientationCheckScheduled = false;

  /// Whether THIS list instance is the one that runs the course tutorial.
  ///
  /// The course page and its full-plan subpage, pushed within the card, can
  /// both be mounted — so exactly one is allowed to drive the sequence. The
  /// course page wins: it is what a learner sees when they open the course. A
  /// preview of an unjoined plan runs nothing — there is no learner progress to
  /// explain — and is excluded by having no room. See
  /// tutorials.instructions.md § Decisions, "The course card shows only on a
  /// joined course's page".
  bool get _hostsTutorial => widget.suggestedOnly && widget.room != null;

  void _registerTutorialLaunchers() {
    if (!_hostsTutorial) return;
    _tutorials
      ..registerLauncher(TutorialEnum.welcome, _launchWelcomeTutorial)
      ..registerLauncher(TutorialEnum.coursePlan, _launchCoursePlanTutorial);
  }

  /// Re-asked on every rebuild source rather than checked once: the quest
  /// outline, the ranked shortlist, and the profile all land asynchronously, and
  /// a single early check would simply find nothing and give up.
  void _maybeStartOrientation() {
    if (!_hostsTutorial) return;
    if (_orientationCheckScheduled) return;
    _orientationCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _orientationCheckScheduled = false;
      _checkOrientation();
    });
    // A post-frame callback only runs if a frame is coming; a re-ask arriving
    // between frames (initCompleter, live-state listeners) would otherwise
    // leave the flag latched true and swallow every later re-ask.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _checkOrientation() {
    if (!mounted) return;

    if (!MatrixState
        .pangeaController
        .userController
        .initCompleter
        .isCompleted) {
      return;
    }

    // The veteran backfill may be about to mark the welcome seen — wait for
    // its one evaluation; resolution re-asks (initState).
    if (!TutorialSeenBackfill.instance.isResolved) return;

    if (!_tutorials.isPending(TutorialEnum.welcome) &&
        !_tutorials.isPending(TutorialEnum.coursePlan)) {
      return;
    }

    // Before resuming, not after: a resume onto a surface that isn't there
    // relaunches a step that immediately dismisses itself again.
    if (MatrixState.pAnyState.getRenderBox(TutorialTargetIds.coursePanel) ==
        null) {
      return;
    }

    if (_tutorials.hasActiveSequence) {
      _tutorials.resumeIfStranded();
      return;
    }

    _tutorials.requestSequence(TutorialSequences.courseOrientationSequence);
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

  Future<void> _launchCoursePlanTutorial() async {
    if (!mounted) return;
    final room = widget.room;
    final courseName =
        room?.getLocalizedDisplayname(MatrixLocals(L10n.of(context))) ?? '';

    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.coursePlan,
        stepsData: [
          // Lights the whole course panel — header, Mission stars and Mission
          // card together — so the step is plainly about THIS course. A
          // full-height target leaves no room beside it, so the card is seated
          // at the bottom of the panel.
          TutorialStepData.single(
            targetKey: TutorialTargetIds.coursePanel,
            canShowNextStep: () => true,
            tooltipArgs: () => [courseName],
          ),
        ],
      ),
      isFocused: true,
    );
  }

  void _onLiveStateSourcesChanged() {
    if (mounted) setState(() {});
    _maybeStartOrientation();
  }

  /// The activity a course ping pointed at, when it's for THIS course.
  /// Previews (no room) never match. See [CoursePingBadgeCache].
  String? get _pingedActivityId {
    final ping = CoursePingBadgeCache.instance.value;
    if (ping == null || ping.courseId != widget.room?.id) return null;
    return ping.activityId;
  }

  /// Hide the ping-bar for good once the pinged section shows in the
  /// viewport. Checked on scroll and post-frame; the section not being built
  /// at all (lazy list, far below the fold) counts as not seen.
  void _checkPingedSectionSeen() {
    if (_pingedSectionSeen || _pingedActivityId == null) return;
    final sectionBox = _pingedSectionKey.currentContext?.findRenderObject();
    final listBox = context.findRenderObject();
    if (sectionBox is! RenderBox ||
        listBox is! RenderBox ||
        !sectionBox.attached ||
        !listBox.attached) {
      return;
    }
    final top = sectionBox.localToGlobal(Offset.zero, ancestor: listBox).dy;
    // Seen once a meaningful slice of the section (or all of it, when the
    // learner scrolled past) is inside the viewport.
    if (top < listBox.size.height - 100.0) {
      setState(() => _seenPingedActivityId = _pingedActivityId);
    }
  }

  /// Scroll to the section [sectionKey] is attached to. The list builds
  /// lazily, so an unbuilt target has no context to ensureVisible — step down
  /// a viewport at a time until it mounts, then settle on it. [animate] false
  /// jumps instead: arriving back on the plan puts the learner where they
  /// left off, rather than playing a scroll they did not ask for.
  Future<void> _scrollToSection(
    GlobalKey sectionKey, {
    bool animate = true,
  }) async {
    while (mounted &&
        sectionKey.currentContext == null &&
        _scrollController.hasClients) {
      final position = _scrollController.position;
      if (position.pixels >= position.maxScrollExtent) break;
      final target = (position.pixels + position.viewportDimension * 0.8).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (animate) {
        await _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 150),
          curve: Curves.linear,
        );
      } else {
        _scrollController.jumpTo(target);
        await WidgetsBinding.instance.endOfFrame;
      }
    }
    final sectionContext = sectionKey.currentContext;
    if (!mounted || sectionContext == null) return;
    await Scrollable.ensureVisible(
      sectionContext,
      duration: animate ? const Duration(milliseconds: 300) : Duration.zero,
      curve: Curves.easeOut,
      alignment: 0.1,
    );
  }

  Future<void> _scrollToPinged() => _scrollToSection(_pingedSectionKey);

  Future<void> _loadAvailableParticipants() async {
    final room = widget.room;
    if (room == null) return; // A preview has no members — nothing to dim.
    // Nor does a course the learner hasn't joined: the server refuses its
    // member list, and an unknown count dims nothing, as on the map (#9707).
    if (room.membership != Membership.join) return;
    final available = await room.availableActivityParticipants();
    // Rebuild only on a real change — the sync handler calls this frequently.
    if (!mounted || available == _availableParticipants) return;
    setState(() => _availableParticipants = available);
  }

  /// Scroll this list from a vertical mouse wheel anywhere over the panel —
  /// including the gaps between cards and the objective headers. Those areas are
  /// hit-transparent, so without an OPAQUE listener the wheel falls straight
  /// through this floating panel to the persistent world map below and zooms it,
  /// while the list (whose own Scrollable only captures a wheel landing on a
  /// card) never moves. Registering on the shared [PointerSignalResolver] yields
  /// to the list's native Scrollable when the wheel IS over a card (it registers
  /// first, being deeper in the tree) and only drives the controller for the
  /// fall-through areas — so there is no double-scroll. See routing.instructions.md.
  void _claimVerticalScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    if (!_scrollController.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      resolved as PointerScrollEvent;
      final position = _scrollController.position;
      final target = (position.pixels + resolved.scrollDelta.dy).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _scrollController.jumpTo(target);
    });
  }

  /// The activity's live map-pin state for the card's frame and pill, its open
  /// sessions, and — for the Waiting state — the roster to draw. Mirrors
  /// the world map's pins, reusing the same resolvers so both surfaces agree:
  ///  * Ongoing wins over Open (the pin ladder). The course-scoped, first-joined
  ///    resume resolver ([Room.activeActivityRoomId]) already collapses multiple
  ///    ongoing rooms to one, so there is at most one Ongoing and it needs no
  ///    count. It splits into Waiting vs Ongoing on the map's exact
  ///    discriminator — [Room.numRemainingRoles] > 0 (seats still empty) →
  ///    [ActivityPinState.ongoingPending] (Waiting), else
  ///    [ActivityPinState.ongoingActive] — and carries the room's roster
  ///    ([Room.largeCardParticipantIds] + remaining seats) so the card can draw
  ///    the same participant row the map's pending pin does.
  ///  * Otherwise, open sessions others started that the learner can join —
  ///    counted from the map's shared [DiscoveredSessionsCache], scoped to the
  ///    sessions this course lists (#9026) (best-effort; the persistent map
  ///    behind this panel keeps it fresh), the same source the activity start
  ///    page seeds its join list from.
  /// A preview (no joined [room]) has no live sessions, so cards stay plain.
  ActivityLiveState _liveStateFor(String activityId) =>
      widget.room?.activityLiveState(activityId) ?? noActivityLiveState;

  /// The [PinSignals] the Priority matrix scores this activity on, built from
  /// the same live state the cards render. `recency` stays 0: open sessions
  /// reach this surface through the discovery cache, which carries no
  /// per-session start time. See [rankSuggestedActivities].
  /// [discussionStandings] is read once per build, for this course
  /// ([DiscussionClientExtension.discussionStandingsIn]), not per activity.
  PinSignals _signalsFor(
    String activityId,
    Set<String> finished,
    Map<String, DiscussionStanding> discussionStandings,
  ) => PinSignals(
    state:
        switch (discussionStandings[activityId]) {
          final standing? => DiscussionCard.stateOf(standing),
          null => null,
        } ??
        _liveStateFor(activityId).state ??
        ActivityPinState.available,
    completionFraction: finished.contains(activityId) ? 1.0 : 0.0,
    pinged: activityId == _pingedActivityId,
  );

  /// The learner's XP per activity from its sessions in their current
  /// language (#9559) — a preview's too, so a course they haven't joined
  /// still shows what they earned in its activities elsewhere. Read once per
  /// build: it walks the rooms.
  Map<String, MissionXpBreakdown> _xpByActivity() =>
      widget.objectivesProvider.client.cachedXpBreakdownByActivity;

  /// The activities the learner has finished
  /// ([QuestsClientExtension.finishedActivityIds]). Read once per build: it
  /// walks the rooms.
  Set<String> _finishedActivityIds() =>
      widget.objectivesProvider.client.finishedActivityIds;

  /// The XP [activityId]'s card shows: its total from [xpByActivity] once the
  /// learner has finished it, else none, so the card wears no stamp while
  /// its only session is still running ([ActivityCarousel.xpByActivity]).
  static int _shownXp(
    Map<String, MissionXpBreakdown> xpByActivity,
    Set<String> finished,
    String activityId,
  ) => finished.contains(activityId) ? xpByActivity[activityId]?.total ?? 0 : 0;

  /// Where a Mission card anchors its language-switch popup.
  static String _languageTargetId(String missionId) =>
      'mission_language_$missionId';

  /// A tap that switches the learner's target language to [language], then
  /// runs [then] — on this page's own context, so a rebuild under the switch
  /// (the outline re-reading in the new display language) can't leave it
  /// acting on a gone widget.
  VoidCallback _switchLanguageThen(
    String missionId,
    LanguageModel language,
    VoidCallback then,
  ) => () async {
    // No question first: tapping into a course's Can-Do or its practice
    // is the learner choosing that course's language.
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => MatrixState.pangeaController.userController
          .updateTargetLanguage(language),
    );
    if (result.isError || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) then();
    });
  };

  void _openMissionDetails(String missionId) => context.go(
    WorkspaceNav.openObjectiveDetail(
      GoRouterState.of(context).uri,
      missionId,
      courseId: widget.room?.id,
    ),
  );

  void _practiceMission(String missionId) =>
      startPractice(context, ConstructTypeEnum.vocab, missionId: missionId);

  /// Reopen session [roomId] from [missionId]'s card or its full plan. The
  /// session takes the card's place, as one started from it does, and the
  /// Mission rides the URL, so closing it reopens the card on that Mission
  /// (quests.instructions.md, "The Mission on show"; routing.instructions.md,
  /// "Closing a panel").
  void _openSession(String roomId, String missionId) {
    PanelEntryIntent.instance.armForSwap();
    final uri = GoRouterState.of(context).uri;
    final location = widget.room == null
        ? WorkspaceNav.openRoomById(uri, roomId)
        : WorkspaceNav.openCourseSession(uri, roomId);
    context.go(WorkspaceNav.selectMission(Uri.parse(location), missionId));
  }

  /// Whether [missionId]'s city is not open to the learner (org quests doc,
  /// "Progression"), given [open] from [_openMissionIds], resolved once per
  /// build or tap rather than per Mission. Null [open]: nothing is closed (a
  /// preview, or a course that is not a trip).
  static bool _isClosed(String missionId, Set<String>? open) =>
      open != null && !open.contains(missionId);

  /// The Missions open to the learner now; null when nothing is closed.
  Set<String>? _openMissionIds() => widget.readOnly
      ? null
      : CourseObjectiveStars.openMissionIds(
          widget.objectivesProvider,
          widget.room,
          DateTime.now(),
        );

  /// When the Mission's city opens: its date on a dated course, else after
  /// the Mission before it.
  String _opensLine(L10n l10n, QuestObjectiveGroup group) {
    final trip = widget.objectivesProvider.trip;
    final groups = widget.objectivesProvider.filteredObjectiveGroups;
    final index = groups.indexWhere(
      (g) => g.objective.id == group.objective.id,
    );
    if (trip?.isDated == true) {
      // The city before this one closes on its date: this one opens then.
      final before = index > 0 ? groups[index - 1].pacing?.dueAt : null;
      if (before != null) {
        return l10n.missionOpensOn(
          missionDueLabel(context, before, groups[index - 1].pacing?.timeZone),
        );
      }
      final start = trip?.startDate;
      if (start != null) {
        return l10n.missionOpensOn(
          missionDueLabel(context, start, trip?.timeZone),
        );
      }
    }
    return l10n.missionOpensAfter(CanDoTerm.singular, index > 0 ? index : 1);
  }

  /// A tap on a closed Mission's activity: the explanation, and, when
  /// entering a closed city at a cost is on, the way in.
  Future<void> _explainClosed(QuestObjectiveGroup group) async {
    final l10n = L10n.of(context);
    if (!Environment.travelCostEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.missionNotYetOpen} · ${_opensLine(l10n, group)}',
          ),
        ),
      );
      return;
    }
    await _enterEarly(group);
  }

  /// Entering a closed city at a cost (org quests doc, "Progression";
  /// behind [Environment.travelCostEnabled] until the resource is decided):
  /// says what it costs, and on Continue opens the Mission's first activity.
  /// Nothing is charged yet: the resource is an open question on
  /// pangeachat/.github#780, so the dialog says so.
  Future<void> _enterEarly(QuestObjectiveGroup group) async {
    final l10n = L10n.of(context);
    final city = group.pacing?.city?.name;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          city == null ? l10n.enterCityEarly : l10n.enterCityEarlyTitle(city),
        ),
        content: Text(l10n.enterCityEarlyBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.continueText),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final first = group.activities.firstOrNull;
    if (first != null) {
      _openActivity(first, group.objective.id, force: true);
    }
  }

  /// Open [ref], listed under [missionId] on the Mission card or the full
  /// course plan.
  void _openActivity(
    QuestActivity ref,
    String missionId, {
    bool force = false,
  }) {
    if (widget.readOnly) return;
    if (ref.plan.activityMode.opensSharedRoom) {
      final own = Matrix.of(context).client
          .discussionStandingFor(ref.activityId, courseId: widget.room?.id)
          .room;
      if (own != null) {
        _openSession(own.id, missionId);
        return;
      }
    }
    if (!force) {
      // A closed city explains instead of opening (org quests doc,
      // "Progression"); an activity in two Missions opens if either is open.
      final groups = widget.objectivesProvider.filteredObjectiveGroups;
      final owners = groups
          .where((g) => g.activities.any((a) => a.activityId == ref.activityId))
          .toList();
      final open = _openMissionIds();
      if (owners.isNotEmpty &&
          owners.every((g) => _isClosed(g.objective.id, open))) {
        _explainClosed(owners.first);
        return;
      }
    }
    final room = widget.room;
    // The activity takes the card's slot, and the pressed card goes with it,
    // so the activity panel that mounts claims focus
    // (routing.instructions.md, "Every panel is a named group to assistive
    // tech").
    PanelEntryIntent.instance.armForSwap();
    if (room == null) {
      // Token-native open; the course context (if any) is kept, so the plan
      // closes back to it. See routing.instructions.md.
      context.go(
        WorkspaceNav.openActivity(
          GoRouterState.of(context).uri,
          ref.activityId,
        ),
      );
      return;
    }
    // Immersive in-course open: the token producer drops the `left=course`
    // card (and any right panel) and keeps the `?c=` scope, so the plan takes
    // the card's slot and backs out to it, and a session started from it
    // closes back to the card. The activity's Mission rides the URL, so the
    // card comes back on it (#9632). A video hero sets the token's autoplay
    // field, which nothing reads today, so nothing plays until tapped.
    context.go(
      WorkspaceNav.selectMission(
        Uri.parse(
          WorkspaceNav.openCourseActivity(
            room.id,
            ref.activityId,
            autoplay:
                ref.plan.heroBlock?.isVideo == true ||
                ref.plan.heroBlock?.isYoutube == true,
            fromCoursePlan: _isFullCoursePlan,
            fromCourseCard: true,
          ),
        ),
        missionId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Re-asked from build, which is the ONLY hook that always runs when the
    // carousel this tutorial points at appears. The quest outline loads
    // asynchronously, so the first frame is a spinner and the carousel does not
    // exist yet; the listeners wired in initState (ping cache, discovery cache,
    // room sync) need not fire when it lands, so the check could sit unasked
    // until something unrelated happened to poke it — which is why the tutorial
    // only showed up on a SECOND visit to the course. Debounced to one
    // post-frame callback by [_maybeStartOrientation].
    _maybeStartOrientation();

    return Semantics(
      label: widget.suggestedOnly
          ? CanDoTerm.singular
          : L10n.of(context).coursePlan,
      container: true,
      child: ValueListenableBuilder(
        valueListenable: widget.objectivesProvider.questLoader,
        builder: (context, state, _) {
          switch (state) {
            case AsyncLoading():
            case AsyncIdle():
              // The course page's Can-Do section shows what it will hold;
              // the full plan, a long list, keeps the spinner.
              return widget.suggestedOnly
                  ? const MissionCardSkeleton()
                  : const Center(child: CircularProgressIndicator.adaptive());
            case AsyncError(error: final error):
              return CourseLoadErrorView(
                error,
                room: widget.room,
                objectivesProvider: widget.objectivesProvider,
              );
            case AsyncLoaded():
              // Per-Mission stars still show once the shared rollup resolves; a
              // preview has no learner progress. (The overall quest-star bar
              // rides above this list on the course page.)
              final groups = widget.objectivesProvider.filteredObjectiveGroups;
              final anchorId = widget.objectivesProvider.anchorMissionId;
              final open = _openMissionIds();
              if (groups.isEmpty) return const EmptyCoursePlanView();

              // Also on the XP cache, whose loading flag the Mission header
              // shimmers on (#9559).
              return ListenableBuilder(
                listenable: Listenable.merge([
                  widget.objectivesProvider.progression,
                  MissionXpCache.instance,
                ]),
                builder: (context, _) {
                  final xpByActivity = _xpByActivity();
                  final finished = _finishedActivityIds();
                  final discussionStandings = widget.objectivesProvider.client
                      .discussionStandingsIn(widget.room?.id);
                  if (widget.suggestedOnly) {
                    // The course page's Mission card and its activities
                    // (#9437), ordered by the same Priority matrix the map
                    // ranks pins by, the learner's own unfinished sessions
                    // first. The row is the Mission's whole queue (#9559):
                    // finished activities stay, ranked after what is still
                    // to do. Empty only while the course is complete or has
                    // no Mission; the page renders its own card for that.
                    final current =
                        widget.objectivesProvider.objectiveGroup(
                          widget.missionId,
                        ) ??
                        widget.objectivesProvider.currentObjectiveGroup;
                    if (current == null) return const SizedBox.shrink();
                    final missionId = current.objective.id;
                    final suggested = rankSuggestedActivities(
                      groups: [current],
                      missionGradient:
                          widget.objectivesProvider.missionGradient,
                      signalsFor: (id) =>
                          _signalsFor(id, finished, discussionStandings),
                      cap: null,
                      includeOngoing: true,
                      includeCompleted: true,
                      // The carousel's own dimming rule, so a card ranks
                      // where it looks.
                      canStart: (activity) => ActivityCarousel.canStart(
                        availableParticipants: _availableParticipants,
                        complete: finished.contains(activity.activityId),
                        live: _liveStateFor(activity.activityId).state != null,
                        roles: activity.plan.req.numberOfParticipants,
                      ),
                    );
                    final ranked = [
                      for (final suggestion in suggested) suggestion.activity,
                    ];
                    // The row leads with a session the learner is already
                    // in (#9559), a roleplay's or a discussion's alike, so a
                    // started activity gets finished before a new one starts;
                    // then a coursemate's open session, then the best
                    // unfinished activity, then a finished one for another
                    // round, then what the course can't fill yet. The row is
                    // never reordered by mode. Each Mission keeps to its own
                    // activities: a session from another Mission resumes from
                    // that Mission's card or Chats.
                    final activities = ranked;
                    final lead = ranked.firstOrNull;
                    // Played and with nothing live: another round.
                    final leadPlayed =
                        lead != null &&
                        widget.room?.activeActivityRoomId(lead.activityId) ==
                            null &&
                        finished.contains(lead.activityId) &&
                        _liveStateFor(lead.activityId).state == null;
                    final hasProgress = widget.room != null;
                    // A joined course in another language than the
                    // learner's (#9559) shows the progress last saved for it,
                    // with no switch line in its place. The Mission's detail
                    // page and its Practice go through the same "switch
                    // language?" popup a send in such a session does. Its
                    // base language can't be switched to, so there the
                    // statement is plain and Practice is hidden.
                    final room = widget.room;
                    final otherLanguage =
                        room != null &&
                        !CourseLanguageScope.courseInTargetLanguage(room);
                    final switchTo = otherLanguage
                        ? CourseLanguageScope.courseSwitchLanguage(room)
                        : null;
                    final closed = _isClosed(missionId, open);
                    final VoidCallback? onPractice = switchTo != null
                        ? _switchLanguageThen(
                            missionId,
                            switchTo,
                            () => _practiceMission(missionId),
                          )
                        : otherLanguage
                        ? null
                        : () => _practiceMission(missionId);
                    final suggestion = ActivityCarousel.suggestedStep(
                      // A closed city has no next step to point at.
                      interactive: !widget.readOnly && !closed,
                      canPractice: onPractice != null,
                      leadActivityId: lead?.activityId,
                      leadPlayed: leadPlayed,
                    );
                    final allGroups =
                        widget.objectivesProvider.filteredObjectiveGroups;
                    return MissionCard(
                      starsTotal: allGroups.length,
                      starsEarned: allGroups
                          .where(
                            (g) =>
                                widget.objectivesProvider
                                    .missionProgress(g.objective.id)
                                    ?.satisfied ==
                                true,
                          )
                          .length,
                      group: current,
                      closed: closed,
                      opensLine: closed
                          ? _opensLine(L10n.of(context), current)
                          : null,
                      onEnterEarly: closed && Environment.travelCostEnabled
                          ? () => _enterEarly(current)
                          : null,
                      onFocus: widget.room == null || widget.readOnly
                          ? null
                          : MapCameraFocusRequests.request,
                      progress: hasProgress
                          ? widget.objectivesProvider.missionProgress(missionId)
                          : null,
                      onDetails: !hasProgress || widget.readOnly
                          ? null
                          : switchTo != null
                          ? _switchLanguageThen(
                              missionId,
                              switchTo,
                              () => _openMissionDetails(missionId),
                            )
                          : otherLanguage
                          ? null
                          : () => _openMissionDetails(missionId),
                      // The popup's anchor, registered only when there is a
                      // switch to offer.
                      languageTargetId: switchTo == null
                          ? null
                          : _languageTargetId(missionId),
                      // A joined course in the learner's language whose
                      // progress hasn't resolved yet.
                      loading: widget.objectivesProvider.progressLoading,
                      // The Mission's activities live in its card: they
                      // are what fills it (#9420).
                      activities: activities.isEmpty && onPractice == null
                          ? null
                          : ActivityCarousel(
                              // In another language, Practice first offers
                              // the switch; in the learner's base language,
                              // which can't be switched to, there is nothing
                              // to practise, so it is hidden, as on the
                              // Mission's detail page.
                              onPractice: onPractice,
                              practiceWordCount: current.lemmas.length,
                              glowPractice: suggestion.practice,
                              glowActivityId: suggestion.activityId,
                              activities: activities,
                              onTap: (activity) {
                                // A session the learner is in reopens its
                                // chat; anything else opens its start page.
                                final ongoingId = widget.room
                                    ?.activeActivityRoomId(activity.activityId);
                                if (ongoingId != null) {
                                  _openSession(ongoingId, missionId);
                                } else {
                                  _openActivity(activity, missionId);
                                }
                              },
                              xpByActivity: (id) =>
                                  _shownXp(xpByActivity, finished, id),
                              liveStateByActivity: _liveStateFor,
                              availableParticipants: _availableParticipants,
                              pingedActivityId: _pingedActivityId,
                              interactive: !widget.readOnly,
                              courseId: widget.room?.id,
                              edgeBleed: widget.rowEdgeBleed,
                            ),
                    );
                  }
                  // Scoped to THIS course: the shared resolution spans every
                  // joined course, and Missions are reused across quests (#7771).
                  final hasProgress =
                      widget.room != null &&
                      widget.objectivesProvider.hasProgressToShow;
                  // The pinged activity's section, for the card badge and the
                  // floating ping-bar. A ping for an activity no longer in the
                  // plan resolves to no badge at all.
                  final pingedActivityId = _pingedActivityId;
                  final pingedGroupIndex = pingedActivityId == null
                      ? -1
                      : groups.indexWhere(
                          (g) => g.activities.any(
                            (a) => a.activityId == pingedActivityId,
                          ),
                        );
                  if (pingedGroupIndex >= 0 && !_pingedSectionSeen) {
                    // Catch the initially-visible case (and any relayout)
                    // that the scroll listener alone would miss.
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _checkPingedSectionSeen(),
                    );
                  }
                  final returnActivityId = _returnActivityId;
                  final returnGroupIndex = returnActivityId == null
                      ? -1
                      : groups.indexWhere(
                          (g) => g.activities.any(
                            (a) => a.activityId == returnActivityId,
                          ),
                        );
                  final returnSectionKey = returnGroupIndex == pingedGroupIndex
                      ? _pingedSectionKey
                      : _returnSectionKey;
                  if (returnGroupIndex >= 0 && !_returnScrollScheduled) {
                    _returnScrollScheduled = true;
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _scrollToSection(returnSectionKey, animate: false),
                    );
                  }
                  final classIndex = CourseObjectiveStars.classLocationIndex(
                    groups,
                    DateTime.now(),
                    trip: widget.objectivesProvider.trip,
                    course: widget.room,
                  );
                  final list = ListView.separated(
                    controller: widget.shrinkWrap ? null : _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8.0),
                    shrinkWrap: widget.shrinkWrap,
                    physics: widget.shrinkWrap
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 24.0),
                    itemBuilder: (context, i) {
                      final group = groups[i];
                      return ObjectiveSection(
                        key: i == pingedGroupIndex
                            ? _pingedSectionKey
                            : i == returnGroupIndex
                            ? _returnSectionKey
                            : null,
                        pingedActivityId: i == pingedGroupIndex
                            ? pingedActivityId
                            : null,
                        collapsed: _collapsedMissionIds.contains(
                          group.objective.id,
                        ),
                        onToggleCollapsed: widget.collapsibleMissions
                            ? () => _toggleMissionCollapsed(group.objective.id)
                            : null,
                        isUpNext: group.objective.id == anchorId,
                        isClassLocation: i == classIndex,
                        closed: _isClosed(group.objective.id, open),
                        index: i + 1,
                        missionCount: groups.length,
                        group: group,
                        progress: hasProgress
                            ? widget.objectivesProvider.missionProgress(
                                group.objective.id,
                              )
                            : null,
                        onTap: (activity) =>
                            _openActivity(activity, group.objective.id),
                        xpByActivity: (id) =>
                            _shownXp(xpByActivity, finished, id),
                        liveStateByActivity: _liveStateFor,
                        availableParticipants: _availableParticipants,
                        interactive: !widget.readOnly,
                        courseId: widget.room?.id,
                      );
                    },
                  );
                  // In a preview the list is embedded in an outer scroll view (shrinkWrap)
                  // with no map behind it, so a wheel can't leak — return it bare. The
                  // standalone course-card panel floats over the map, so capture the wheel
                  // OPAQUELY across the whole panel: the gaps between cards and the
                  // objective headers are hit-transparent, and a wheel there would zoom the
                  // map instead of scrolling the list. See [_claimVerticalScroll].
                  if (widget.shrinkWrap) return list;
                  return Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerSignal: _claimVerticalScroll,
                    child: Stack(
                      children: [
                        list,
                        // The pinged activity is below the fold: float a bar
                        // that scrolls to it. It latches hidden once the
                        // section has been seen (#8319).
                        if (pingedGroupIndex >= 0 && !_pingedSectionSeen)
                          Positioned(
                            bottom: 16.0,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: _PingedActivityBar(onTap: _scrollToPinged),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              );
          }
        },
      ),
    );
  }
}

/// The floating "pinged activity below" pill: bell + label + down arrow.
/// Tapping it scrolls the plan to the pinged activity's section.
class _PingedActivityBar extends StatelessWidget {
  final VoidCallback onTap;

  const _PingedActivityBar({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final onJoinable = ActivityPinState.joinable.onBodyColor(context);
    return Material(
      color: ActivityPinState.joinable.bodyColor(context),
      elevation: 4.0,
      borderRadius: BorderRadius.circular(24.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(24.0),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8.0,
            children: [
              Icon(Icons.notifications_outlined, size: 18.0, color: onJoinable),
              Text(
                L10n.of(context).pingedActivity,
                style: TextStyle(
                  color: onJoinable,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Icon(Icons.arrow_downward, size: 18.0, color: onJoinable),
            ],
          ),
        ),
      ),
    );
  }
}

/// [QuestLoadErrorView] with the actions of a joined course, for the course
/// page and its low phone panel alike. A preview ([room] null) offers none: its
/// retry would read the same preview again.
class CourseLoadErrorView extends StatelessWidget {
  final Object error;
  final Room? room;
  final QuestObjectivesLoader objectivesProvider;

  /// See [QuestLoadErrorView.compact].
  final bool compact;

  const CourseLoadErrorView(
    this.error, {
    required this.room,
    required this.objectivesProvider,
    this.compact = false,
    super.key,
  });

  /// Builds [course]'s Can-Do list from the quest its admin confirmed, the
  /// way "Add a course plan" saves one, which asks the server again first.
  /// The saved list's arrival reloads the page. A failure is shown and loads
  /// again, which shows the missing-course state for a quest that has since
  /// gone; so does a list the server turned out to have, which is kept and
  /// shown in place of a new one.
  Future<void> _confirmQuest(
    BuildContext context,
    Room course,
    QuestPlan quest,
  ) async {
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => course.addCourseToSpace(
        quest.id,
        targetLanguage: course.coursePlan?.l2 ?? quest.targetLanguage,
      ),
    );
    if (!context.mounted) return;
    if (result.isError || result.result == true) objectivesProvider.retryLoad();
  }

  @override
  Widget build(BuildContext context) {
    final course = room;
    return QuestLoadErrorView(
      error,
      compact: compact,
      showAddCourse: course?.isRoomAdmin == true,
      onRetry: course == null
          ? null
          : () {
              objectivesProvider.retryLoad();
              CourseReloadRequests.request();
            },
      onConfirmQuest: course == null
          ? null
          : (quest) => _confirmQuest(context, course, quest),
    );
  }
}

/// The course plan's failed-load state. A missing quest (#7479) offers an
/// admin the re-select CTA and tells everyone else to ask their teacher
/// (#380). A Can-Do list the server says the course does not have asks an
/// admin to confirm the course's quest ([onConfirmQuest]; client#9828,
/// client#10346). A damaged one tells a member to ask their teacher. Any
/// other failure offers [onRetry].
@visibleForTesting
class QuestLoadErrorView extends StatelessWidget {
  final Object error;
  final bool showAddCourse;

  /// Loads again after a failure that may pass, such as a lost connection or a
  /// list that is not there yet; null offers none.
  final VoidCallback? onRetry;

  /// Builds the Can-Do list of a course that has none from the quest its
  /// admin confirmed; null offers none.
  final ValueChanged<QuestPlan>? onConfirmQuest;

  /// For the low phone panel, whose body is about 92 px high: the button stays
  /// in view and the message scrolls in what is left. Needs a bounded height.
  final bool compact;

  /// The least height that stacks a line of text on a button.
  static const double _stackedMinHeight = 72.0;

  /// The most of the compact form its button may take; a full-size button fits
  /// in it at a phone's normal height.
  static const double _maxButtonShare = 0.6;

  const QuestLoadErrorView(
    this.error, {
    super.key,
    required this.showAddCourse,
    required this.onRetry,
    this.onConfirmQuest,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final onRetry = this.onRetry;
    final onConfirmQuest = this.onConfirmQuest;
    final questToConfirm =
        error is CourseListUnreadableException &&
            error.problem == CourseListProblem.missing &&
            showAddCourse &&
            onConfirmQuest != null
        ? error.questToConfirm
        : null;
    // An admin whose list is damaged is offered a retry below, never a
    // button that writes over it (client#10346).
    final String? reselectMessage = switch (error) {
      MissingQuestException() => l10n.missingCourseOutline,
      CourseListUnreadableException(problem: CourseListProblem.damaged)
          when !showAddCourse =>
        error.message(l10n),
      _ => null,
    };

    final String message;
    // The next step, under a message with no retry of its own.
    String? nextStep;
    Widget? action;
    if (questToConfirm != null && onConfirmQuest != null) {
      message = (error as CourseListUnreadableException).message(l10n);
      nextStep = l10n.confirmCourseQuestPrompt(questToConfirm.name);
      action = _LoadErrorButton(
        onPressed: () => onConfirmQuest(questToConfirm),
        icon: Icons.check,
        label: l10n.confirmCourseQuest,
      );
    } else if (reselectMessage != null) {
      message = reselectMessage;
      // An admin re-selects; a member can't, so they are pointed at who can.
      nextStep = showAddCourse
          ? l10n.pickNewCoursePlan
          : l10n.askTeacherForNewCourse;
      if (showAddCourse) {
        action = _LoadErrorButton(
          onPressed: () => context.go(
            WorkspaceNav.openCoursePage(
              GoRouterState.of(context).uri,
              RoomSubpageEnum.addcourse,
            ),
          ),
          icon: Icons.map_outlined,
          label: l10n.addCoursePlan,
        );
      }
    } else {
      message = error is CourseListUnreadableException
          ? error.message(l10n)
          : error.toLocalizedString(context);
      if (onRetry != null) {
        action = TextButton(onPressed: onRetry, child: Text(l10n.tryAgain));
      }
    }

    final messageStyle = compact
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyLarge;
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      spacing: compact ? 0.0 : 12.0,
      children: [
        if (nextStep == null)
          ErrorIndicator(message: message)
        else ...[
          Semantics(
            container: true,
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: messageStyle?.copyWith(color: theme.colorScheme.outline),
            ),
          ),
          Text(
            nextStep,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ],
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final message = Expanded(
              child: Center(child: SingleChildScrollView(child: text)),
            );
            // A phone on its side leaves room for one line only.
            if (constraints.maxHeight < _stackedMinHeight) {
              return Row(
                children: [
                  message,
                  if (action != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * _maxButtonShare,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        // Without the space around it that a button normally
                        // keeps, it hardly has to shrink.
                        child: Theme(
                          data: theme.copyWith(
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: action,
                        ),
                      ),
                    ),
                ],
              );
            }
            return Column(
              children: [
                message,
                // At a large text size the button shrinks to its share, so it
                // never pushes the message or itself out of view.
                if (action != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * _maxButtonShare,
                    ),
                    child: FittedBox(fit: BoxFit.scaleDown, child: action),
                  ),
              ],
            );
          },
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: action is _LoadErrorButton
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          spacing: 12.0,
          children: [text, ?action],
        ),
      ),
    );
  }
}

/// The filled button of [QuestLoadErrorView].
class _LoadErrorButton extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  final String label;

  const _LoadErrorButton({
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
    onPressed: onPressed,
    icon: Icon(icon, size: 20.0),
    label: Text(label),
    style: FilledButton.styleFrom(
      backgroundColor: Theme.of(context).colorScheme.primary,
      foregroundColor: Theme.of(context).colorScheme.onPrimary,
      padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 16.0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.0)),
    ),
  );
}
