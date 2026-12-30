import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/panel_registry.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_practice_token.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_token.dart';
import 'package:fluffychat/features/navigation/token_params/course_details_token.dart';
import 'package:fluffychat/features/navigation/token_params/grammar_analytics_token.dart';
import 'package:fluffychat/features/navigation/token_params/objective_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/token_params/settings_token.dart';
import 'package:fluffychat/features/navigation/token_params/vocab_analytics_token.dart';
import 'package:fluffychat/features/navigation/workspace_query.dart';
import 'package:fluffychat/pangea/spaces/course_access_filter.dart';
import 'package:fluffychat/routes/chat/chat_details/invite/pangea_invitation_selection.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';

/// Builds workspace location strings by adding or removing panel tokens on the
/// current URL, preserving the path and every other query param. The URL is the
/// single source of truth for which panels are open (see
/// `routing.instructions.md`), so every open/close routes through here and then
/// `context.go(...)` rather than mutating app-state.
///
/// This is the one writer for internal navigation. A surface that needs a
/// navigation these helpers cannot express gets a new helper here, so the
/// grammar stays in one place; feature code never builds a path literal or
/// edits the query by hand (navigation_guardrails_test). Each surface has one
/// canonical entry point on every form factor, so the same tap behaves the
/// same on a phone and a desktop: the narrow chrome changes how panels are
/// drawn, never the URL grammar, the tokens or these helpers.
///
/// The raw query is reassembled by hand instead of via `Uri.replace`'s
/// `queryParameters`, which would percent-encode a second time and corrupt a
/// token whose param is already encoded (an encoded construct's `%7B` etc.).
abstract class WorkspaceNav {
  /// The last URL the router resolved to, so [preserveOpenPanels] can tell a
  /// left-navigation (a path change) from a panel open/close (a same-path query
  /// change). go_router's redirect only sees the destination, so the previous
  /// URL has to be remembered here.
  static Uri? _lastResolvedUri;

  /// Keep the open RIGHT panels across navigation. The right column is the
  /// learner's persistent companion (analytics, a detail, a review), so a
  /// section navigation — a path change whose destination doesn't itself name
  /// panels — carries the previous `right=` list forward instead of dropping it
  /// (which is what a bare `context.go('/path')` would do). The `left=` list is
  /// section *content* and is deliberately NOT carried: moving to a new section
  /// shows that section (its `_MainView`/default), not the prior section's left
  /// panels. Opening or closing a panel is a same-path query change and is left
  /// exactly as written. Wired as the router's top-level redirect; returns a
  /// rewritten location or null to accept as-is.
  static String? preserveOpenPanels(Uri destination) {
    final last = _lastResolvedUri;
    // The world map is home: arriving at it with no panels of its own is a
    // deliberate clear-all (the World control), so never carry the right-column
    // companions forward onto it. See `routing.instructions.md`.
    if (destination.path == PRoutes.world && destination.query.isEmpty) {
      _lastResolvedUri = destination;
      return null;
    }
    final namesPanels = destination.query
        .split('&')
        .any(
          (p) =>
              p == 'right' ||
              p == 'left' ||
              p.startsWith('right=') ||
              p.startsWith('left='),
        );
    // No history yet, an explicit panel set, or a same-path change → accept.
    if (last == null || namesPanels || destination.path == last.path) {
      _lastResolvedUri = destination;
      return null;
    }
    final carried = last.query
        .split('&')
        .where((p) => p.startsWith('right='))
        .toList();
    if (carried.isEmpty) {
      _lastResolvedUri = destination;
      return null;
    }
    final query = [
      if (destination.query.isNotEmpty) destination.query,
      ...carried,
    ].join('&');
    final target = '${destination.path}?$query';
    // Record the rewritten target so the redirect re-run accepts it (same path).
    _lastResolvedUri = Uri.parse(target);
    return target;
  }

  /// Add [token] to the `left` list (deduped). [atStart] places it at the left
  /// edge of the column rather than the inside.
  static String openLeft(
    Uri current,
    PanelToken token, {
    bool atStart = false,
  }) => _mutate(current, 'left', (tokens) => _add(tokens, token, atStart));

  /// Open (or replace) a DETAIL panel, enforcing the registry's **sibling**
  /// groups across BOTH columns: any open token that shares a sibling group with
  /// [token] is dropped (siblings can't coexist — one live view; one "zoom"
  /// detail across columns; see [PanelDef.siblingGroups]). The token seats in its
  /// own column — a right detail blooms at the front (left of its master); a left
  /// detail appends (after the list/course it details). This is the one
  /// generalized detail open; the named helpers below delegate to it. See
  /// `routing.instructions.md`.
  static String openDetail(Uri current, PanelToken token) {
    final col = token.type.def.column;
    return _mutateBoth(
      current,
      (left) => _placeDetail(left, token, PanelColumn.left, col),
      (right) => _placeDetail(right, token, PanelColumn.right, col),
    );
  }

  /// Drop siblings (and the token itself, for dedup) from one column's list,
  /// then append [token] when it belongs to [thisCol]. Canonical order is
  /// master-first in both columns (routing.instructions.md), so a detail
  /// appends after its master; edge-justification of the right column is the
  /// renderer's job, not the URL's. The other column just sheds siblings.
  static List<PanelToken> _placeDetail(
    List<PanelToken> tokens,
    PanelToken token,
    PanelColumn thisCol,
    PanelColumn tokenCol,
  ) {
    final next = tokens
        .where((t) => t != token && !_areSiblings(token, t))
        .toList();
    if (thisCol == tokenCol) next.add(token);
    return next;
  }

  /// True when [a] and [b] are **siblings** — they share any sibling group (per
  /// the registry), so they can't coexist and one replaces the other.
  static bool _areSiblings(PanelToken a, PanelToken b) {
    final ga = a.type.def.siblingGroups;
    final gb = b.type.def.siblingGroups;
    return ga.any(gb.contains);
  }

  /// A live room (chat) is a left detail in the `liveView` group, so opening one
  /// drops any other room/session and leaves the right column untouched.
  static String openExclusiveLeftRoom(Uri current, PanelToken token) =>
      openDetail(current, token);

  /// Open a live chat by ROOM ID from anywhere — the token-native replacement
  /// for every `context.go('/rooms/<id>')` path literal. [subPage] pushes a
  /// sub-page onto the room's own stack (`details`, `search`, …); [event] rides
  /// as the room token's `e/<eventId>` field (jump-to-message on the main
  /// timeline) instead of a loose `?event=` query — everything the panel needs
  /// rides in its token (routing.instructions.md).
  static String openRoomById(
    Uri current,
    String roomId, {
    String? subPage,
    String? event,
  }) {
    final id = shortRoomId(roomId);
    final param = RoomTokenParam(id: id, subpage: subPage, eventId: event);
    return WorkspaceQuery.location(
      PRoutes.world,
      WorkspaceQuery.parts(
        Uri.parse(openExclusiveLeftRoom(current, RoomPanelToken(param))).query,
      ),
    );
  }

  /// A completed-activity `session` review (opened from the Stars archive) is a
  /// left detail in BOTH `liveView` and `detail`, so opening it drops any other
  /// room/session AND any vocab/grammar detail (one detail across columns). It
  /// ALSO drops the open `course` card and its `coursepage` so the review isn't
  /// rendered behind a still-open course window (#7106) — the Stars archive is
  /// this helper's only caller, and a live in-course session opens via
  /// [openExclusiveLeftRoom] (+ [openCourse]) instead, so the course is
  /// only dropped on the Stars path. (Not a shared sibling group: that would
  /// evict the course on every room/vocab/grammar/practice open too.)
  static String openExclusiveSession(Uri current, String roomId) {
    final token = SessionPanelToken(RoomTokenParam(id: shortRoomId(roomId)));

    return _mutateBoth(current, (left) {
      final next = left
          .where(
            (t) =>
                t != token && !_areSiblings(token, t) && !t.type.isCoursePanel,
          )
          .toList();
      next.add(token);
      return next;
    }, (right) => right.where((t) => !_areSiblings(token, t)).toList());
  }

  /// Open a vocab/grammar construct detail beside its `analytics` summary
  /// master, seated on [view]'s tab from a cold start. See
  /// [_openAnalyticsDetail].
  static String openConstructDetail(
    Uri current,
    ConstructTypeEnum view, {
    ConstructIdentifier? constructId,
  }) {
    final PanelToken detail = view == ConstructTypeEnum.vocab
        ? VocabAnalyticsPanelToken(
            VocabAnalyticsTokenParam(constructId: constructId),
          )
        : GrammarAnalyticsPanelToken(
            GrammarAnalyticsTokenParam(constructId: constructId),
          );
    return _openAnalyticsDetail(current, detail, masterTab: view.indicator);
  }

  /// Pick the Mission the course card, its collapsed header and the course
  /// map show: `?mission=<missionId>` beside `?c=`, every other part kept.
  /// [selectedMissionIdFor] reads it back.
  static String selectMission(Uri current, String missionId) {
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {'mission'});
    parts.add('mission=${Uri.encodeComponent(missionId)}');
    return WorkspaceQuery.location(current.path, parts);
  }

  /// Open a Learning Objective's detail beside the Learning Objectives list
  /// (the analytics `activities` master). [courseId] is the course it was
  /// opened from, so the detail shows that course's numbers (#9559). See
  /// [_openAnalyticsDetail].
  static String openObjectiveDetail(
    Uri current,
    String missionId, {
    String? courseId,
  }) => _openAnalyticsDetail(
    current,
    ObjectivePanelToken(
      ObjectiveTokenParam(missionId: missionId, courseId: courseId),
    ),
    masterTab: ProgressIndicatorEnum.activities,
  );

  /// Open [detail] after its `analytics` master as the one "zoom" detail
  /// across columns: drops every sibling (another construct or Mission
  /// detail, practice, a left `session` review), seats the master on
  /// [masterTab] from a cold start, and appends the detail — master-first
  /// canonical order, with the renderer blooming it to the left of the
  /// edge-justified master. It also closes an open settings menu or page:
  /// analytics and settings take turns on the right, as [openSettings] closes
  /// analytics (#9639). See `routing.instructions.md`.
  static String _openAnalyticsDetail(
    Uri current,
    PanelToken detail, {
    required ProgressIndicatorEnum masterTab,
  }) => _mutateBoth(
    current,
    (left) => left.where((t) => !_areSiblings(detail, t)).toList(),
    (right) {
      final next = right
          .where(
            (t) =>
                t != detail &&
                !_areSiblings(detail, t) &&
                !t.type.isSettingsPanel,
          )
          .toList();
      if (!next.any((t) => t.type == PanelTypesEnum.analytics)) {
        next.insert(
          0,
          AnalyticsPanelToken(AnalyticsTokenParam(subpage: masterTab)),
        );
      }
      next.add(detail);
      return next;
    },
  );

  /// Open a practice session as a right-column panel that **takes over the
  /// analytics surface**: it clears the analytics master and any vocab/grammar
  /// detail on the right (and a left `session` review — practice shares the one
  /// "detail" slot across columns), then seats `practice:<type>` at the front.
  /// It also closes an open settings menu or page, the mirror of [openSettings]
  /// closing practice: left open, settings would fold the new practice panel
  /// behind it (#9639).
  /// While practice is open no vocab/grammar list or detail can be viewed —
  /// opening one drops practice (the registry `detail` group), and tapping the
  /// cluster's analytics replaces the whole right column. Practice is a normal
  /// bounded panel, not a route or a fullscreen surface, and not a detail of
  /// the analytics master: it hides that surface while live, so closing it
  /// could never reveal it. See `routing.instructions.md`.
  /// [missionId] scopes the session to a Mission's target vocabulary (#9438);
  /// [activityRoomId] scopes it to that activity session's words (#10060).
  /// The scope rides the token so it survives a panel swap and can be linked.
  static String openPractice(
    Uri current,
    ConstructTypeEnum type, {
    String? missionId,
    String? activityRoomId,
  }) => _mutateBoth(
    current,
    (left) => left.where((t) => t.type != PanelTypesEnum.session).toList(),
    (right) {
      final next = right
          .where((t) => !t.type.isAnalyticsPanel && !t.type.isSettingsPanel)
          .toList();
      next.insert(
        0,
        AnalyticsPracticePanelToken(
          AnalyticsPracticeTokenParam(
            constructType: type,
            missionId: missionId,
            activityRoomId: activityRoomId,
          ),
        ),
      );
      return next;
    },
  );

  /// Switch the workspace to course [spaceId]: set the `?c=<id>` scope
  /// filter AND a `course` left panel (at [tab] in its param if given),
  /// replacing any prior course filter/token. Keeps the chat list, the right
  /// column, and every other query. This is the token-native "open this course
  /// from anywhere" used when navigating to a course outside its current filter
  /// (joins, activity-session returns) — the tab must ride the token param, so a
  /// bare `?tab=` query cannot express it. See `routing.instructions.md`.
  static String openCourse(
    Uri current,
    String spaceId, {
    SpaceSettingsTabs? tab,
  }) {
    final lists = parseOpenPanels(current);
    final left = <PanelToken>[
      // Drop any prior course token, the Courses launcher (`addcourse`), a stale
      // management page (`coursepage`), and an open immersive `activity` —
      // picking/re-showing a course card is an exit FROM the activity (the
      // in-course "Pick different activity" / "Return to course" buttons route
      // here), so the live-view activity must not co-render beside the card
      // (#7385). A live `room` is kept (a course can scope a chat).
      ...lists.left.where((t) => !t.type.shouldDropOnOpenCourse),
      // The course seats LAST, after whatever it is opening over
      // (routing.instructions.md → Closing a panel: X or back arrow). The
      // card and its collapsed state then occupy the same end of the column,
      // so collapsing hands the freed width to the panel beside it without
      // moving it
      // ([#9037](https://github.com/pangeachat/client/issues/9037)).
      CoursePanelToken(
        tab != null ? CourseDetailsTokenParam(activeTab: tab) : null,
      ),
    ];
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {
      'c',
      'left',
      // The picked Mission belongs to the course it was picked in; another
      // course opens on its own current Mission.
      if (current.queryParameters['c'] != shortRoomId(spaceId)) 'mission',
    });
    final query = <String>[
      'c=${Uri.encodeComponent(shortRoomId(spaceId))}',
      'left=${left.map((t) => t.encode()).join(',')}',
      ...parts,
    ];
    return WorkspaceQuery.location(PRoutes.world, query);
  }

  /// Switch the LEFT SECTION to course [spaceId] — a rail / bottom-nav section
  /// tap. Sets the `?c=` context and REPLACES the open left panels with the
  /// course card ([tab] in its param), keeping a live room only when
  /// [keepRoom]; the right column and other query survive. Unlike
  /// [openCourse] (an in-content course open, which keeps the chat
  /// list), a section switch replaces the left column
  /// (routing.instructions.md). This is the token-native replacement for the
  /// old `setSection(uri, PRoutes.course(id), …)` hybrid that bounced through
  /// the legacy redirect. [tab] seats the card on a specific tab instead of
  /// its default — e.g. a knock-badged course opens on Chats so the admin
  /// lands on the pending knock (#8139).
  static String openCourseSection(
    Uri current,
    String spaceId, {
    bool keepRoom = true,
    bool clearRight = false,
    SpaceSettingsTabs? tab,
  }) {
    final lists = parseOpenPanels(current);
    final left = <PanelToken>[
      if (keepRoom) ...lists.left.where((t) => t.type == PanelTypesEnum.room),
      // Last, like every other course open (#9037).
      CoursePanelToken(
        tab != null ? CourseDetailsTokenParam(activeTab: tab) : null,
      ),
    ];
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {
      'c',
      'left',
      // Single-column: a rail section closes an open right panel (peers in
      // the same slot — see setSection's clearRight).
      if (clearRight) 'right',
      // As in [openCourse]: another course opens on its own current Mission.
      if (current.queryParameters['c'] != shortRoomId(spaceId)) 'mission',
    });
    final query = <String>[
      'c=${Uri.encodeComponent(shortRoomId(spaceId))}',
      'left=${left.map((t) => t.encode()).join(',')}',
      ...parts,
    ];
    return WorkspaceQuery.location(PRoutes.world, query);
  }

  /// Open a section of the currently focused course's single-page card —
  /// scrolled to [tab]'s section, or, with [expanded], that section's full
  /// subpage pushed within the card (`<section>/all` in the token param).
  static String openCourseTab(
    Uri current, {
    SpaceSettingsTabs? tab,
    bool expanded = false,
  }) => _mutate(current, 'left', (tokens) {
    // Drop any prior course token AND an open immersive `activity` — showing
    // the course card is an exit from the activity, so the live-view activity
    // must not co-render beside it (#7385). A live `room` is kept.
    final next = tokens
        .where(
          (t) =>
              t.type != PanelTypesEnum.course &&
              t.type != PanelTypesEnum.activity,
        )
        .toList();
    // Last, like every other course open (#9037).
    next.add(
      CoursePanelToken(
        CourseDetailsTokenParam(activeTab: tab, expanded: expanded),
      ),
    );
    return next;
  });

  /// Open a course-management page (invite / edit / permissions /
  /// emotes / change-course) as the course card's DETAIL — a `coursepage` panel
  /// beside the `course` master that coexists when width allows and folds to a
  /// push when not, mirroring settings menu→page ([openSettings]). The card's
  /// space rides in the `?c=<id>` scope (preserved here), so the page
  /// param is just the page id, with an optional trailing `/<filter>` — the
  /// invite page's initial contact filter, folded into the token instead of a
  /// loose `?filter=` query (routing.instructions.md). One management page at a
  /// time (the registry `coursepage` exclusive group drops any prior one).
  static String openCoursePage(
    Uri current,
    RoomSubpageEnum? page, {
    InvitationFilter? filter,
    String? courseId,
    String? initialLanguageFilter,
    LanguageLevelTypeEnum? levelFilter,
  }) {
    return openDetail(
      current,
      CoursePagePanelToken(
        RoomSubpageTokenParam(
          subpage: page,
          inviteFilter: filter,
          courseId: courseId,
          initialLanguageFilter: initialLanguageFilter,
          levelFilter: levelFilter,
        ),
      ),
    );
  }

  /// Open course [spaceId]'s management [page] (invite / edit / …) from
  /// ANYWHERE: set the `?c=<id>` scope + `course` card, then the
  /// `coursepage:<page>` detail beside it. Same shape as [openCoursePage] on the
  /// already-scoped course — use this when the target course may not be the
  /// current filter (e.g. inviting knocking users from a space tile, or from an
  /// activity session). See `routing.instructions.md`.
  static String openCoursePageFor(
    Uri current,
    String spaceId,
    RoomSubpageEnum page, {
    InvitationFilter? filter,
  }) => openCoursePage(
    Uri.parse(openCourse(current, spaceId)),
    page,
    filter: filter,
  );

  /// Open an in-course activity as the immersive `left=activity:` panel over
  /// the course-scoped map — the token-native producer for "open this activity
  /// in its course". Sets the `?c=<spaceId>` course context and seats the
  /// activity as the SOLE left token (no chat list / room / course card beside
  /// it): an activity is an immersive task that claims the single live view —
  /// its registry `liveView` sibling group drops any open `room`/`session`, and
  /// starting the session (which opens a `room` token) drops the activity in
  /// turn. The surviving context keeps the plan's close a back-arrow that
  /// reopens the card. [launch] skips the lobby straight to role selection;
  /// [roomId] reopens/rejoins a specific session room; [autoplay] asks for
  /// the hero media (block 0) to start muted, a field nothing reads today
  /// (see [ActivityTokenParam]); [fromCoursePlan] marks an open
  /// from the card's full course plan, so the back-arrow reopens that page;
  /// [fromCourseCard] marks any open from the card, so a session started from
  /// it closes back to the card (#9632) — all five ride as fields of the
  /// activity token's param ([ActivityTokenParam]), never as loose query
  /// params.
  ///
  /// Inbound `/courses/:id?activity=` external links and the standalone
  /// `/<uuid>` link map to this same token form through `legacy_redirects`. The
  /// clean-left seating also fixes #7267 (the legacy path producer re-opened
  /// `left=course` beside the activity). See `routing.instructions.md`.
  static String openCourseActivity(
    String spaceId,
    String activityId, {
    bool launch = false,
    String? roomId,
    bool autoplay = false,
    bool fromCoursePlan = false,
    bool fromCourseCard = false,
  }) {
    final token = ActivityPanelToken(
      ActivityTokenParam(
        activityId: activityId,
        roomId: roomId,
        launch: launch,
        autoplay: autoplay ? 0 : null,
        fromCoursePlan: fromCoursePlan,
        fromCourseCard: fromCourseCard,
      ),
    );

    final parts = <String>[
      'c=${Uri.encodeComponent(shortRoomId(spaceId))}',
      'left=${token.encode()}',
    ];

    return WorkspaceQuery.location(PRoutes.world, parts);
  }

  /// Reopen session [roomId] from the open course card (a session the
  /// learner is in, from its Mission card's Play or its card in the row or
  /// the full plan). It is seated as a session started from the card is
  /// ([openCourseActivity], then the room replacing the plan): the sole left
  /// token, marked [RoomTokenParam.fromCourseCard], so closing it reopens the
  /// card on the Mission riding `?mission=` ([closeLeftRoom]) rather than
  /// uncovering the full plan it was opened over. The course scope and the
  /// right column stay.
  static String openCourseSession(Uri current, String roomId) =>
      setLeft(current, [
        RoomPanelToken(
          RoomTokenParam(id: shortRoomId(roomId), fromCourseCard: true),
        ),
      ]);

  /// Start [activityId]'s session from its open plan in course [spaceId]:
  /// [openCourseActivity] with launch, keeping where the plan was opened from
  /// and the Mission picked in that course, so the plan's back arrow and the
  /// session's close still return there (#9632; quests.instructions.md, "The
  /// Mission on show").
  static String launchCourseActivity(
    Uri current,
    String spaceId,
    String activityId,
  ) {
    final opened = activityInfoFor(current);
    final launch = openCourseActivity(
      spaceId,
      activityId,
      launch: true,
      fromCoursePlan: opened?.fromCoursePlan ?? false,
      fromCourseCard: opened?.fromCourseCard ?? false,
    );
    final missionId = current.queryParameters['c'] == shortRoomId(spaceId)
        ? selectedMissionIdFor(current)
        : null;
    return missionId == null
        ? launch
        : selectMission(Uri.parse(launch), missionId);
  }

  /// Back from the role step of a start to the activity's own page: the same
  /// location with the activity token's launch dropped, so where the page was
  /// opened from, the course and the Mission all stay (#10149).
  static String backFromActivityLaunch(Uri current) => _mutate(
    current,
    'left',
    (tokens) => [
      for (final token in tokens)
        if (token.param case final ActivityTokenParam param)
          ActivityPanelToken(
            ActivityTokenParam(
              activityId: param.activityId,
              roomId: param.roomId,
              autoplay: param.autoplay,
              fromCoursePlan: param.fromCoursePlan,
              fromCourseCard: param.fromCourseCard,
              fromJoinList: param.fromJoinList,
            ),
          )
        else
          token,
    ],
  );

  /// Seat [activityId] as the SOLE left `activity:` token over the current
  /// map — the token-native "open this activity from here" (a map pin tap, a
  /// start-page reopen). Session binding, launch, and autoplay ride the
  /// token's fields. **The course context is never consumed**
  /// (routing.instructions.md): a pin on a course-scoped map keeps `?c=` (so
  /// the plan closes with a back-arrow to the course), a pin on the world map
  /// has none (so it closes with an X). The right column is left untouched —
  /// an activity is a left-column live view, independent of an open analytics
  /// panel.
  static String openActivity(
    Uri current,
    String activityId, {
    String? roomId,
    bool launch = false,
    int? autoplay,
  }) {
    return _mutate(
      current,
      'left',
      (_) => roomId != null
          ? [RoomPanelToken(RoomTokenParam(id: roomId))]
          : [
              ActivityPanelToken(
                ActivityTokenParam(
                  activityId: activityId,
                  roomId: roomId,
                  launch: launch,
                  autoplay: autoplay,
                ),
              ),
            ],
    );
  }

  /// Open session [roomId] of [activityId] INSIDE the activity panel — the
  /// token keeps the activity and binds the room — so a session viewed from
  /// the join list closes with a back arrow to that list rather than an X.
  /// The course context, if any, is kept, and so is where the activity was
  /// opened from (#9367, #9632).
  static String openActivitySession(
    Uri current,
    String activityId,
    String roomId,
  ) => _mutate(
    current,
    'left',
    (_) => [
      ActivityPanelToken(
        ActivityTokenParam(
          activityId: activityId,
          roomId: roomId,
          fromCoursePlan: activityInfoFor(current)?.fromCoursePlan ?? false,
          fromCourseCard: activityInfoFor(current)?.fromCourseCard ?? false,
          fromJoinList: true,
        ),
      ),
    ],
  );

  /// Back out of a session viewed inside [activityId]'s panel to the activity
  /// itself, keeping the course context and where the activity was opened
  /// from (#9367, #9632), so the activity's own back arrow still returns there.
  static String closeActivitySession(Uri current, String activityId) => _mutate(
    current,
    'left',
    (_) => [
      ActivityPanelToken(
        ActivityTokenParam(
          activityId: activityId,
          fromCoursePlan: activityInfoFor(current)?.fromCoursePlan ?? false,
          fromCourseCard: activityInfoFor(current)?.fromCourseCard ?? false,
        ),
      ),
    ],
  );

  /// Drop the open `activity` token, keeping the rest of the workspace —
  /// notably the course context, which a close never consumes
  /// (routing.instructions.md). [reopenCourseCard] additionally reseats the
  /// `course` card over a surviving context (the plan's back-arrow target) —
  /// on its full course plan when the activity was opened from there (#9367).
  /// Emits the world path: activity overlays only ever ride over the map.
  static String dropActivityOverlay(
    Uri current, {
    bool reopenCourseCard = false,
  }) {
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {'left'});
    final left = parseOpenPanels(
      current,
    ).left.where((t) => t.type != PanelTypesEnum.activity).toList();
    if (reopenCourseCard &&
        activeSpaceIdFor(current) != null &&
        left.every((t) => t.type != PanelTypesEnum.course)) {
      // Last, like every course open (#9037).
      left.add(
        CoursePanelToken(
          activityInfoFor(current)?.fromCoursePlan == true
              ? const CourseDetailsTokenParam(
                  activeTab: SpaceSettingsTabs.course,
                  expanded: true,
                )
              : null,
        ),
      );
    }
    if (left.isNotEmpty) {
      parts.add('left=${left.map((t) => t.encode()).join(',')}');
    }
    return WorkspaceQuery.location(PRoutes.world, parts);
  }

  /// Replace the whole `left` list (e.g. tapping a top-level section: Chats,
  /// the avatar/profile). The `right` list and other query params are preserved.
  static String setLeft(Uri current, List<PanelToken> tokens) =>
      _mutate(current, 'left', (_) => tokens);

  /// Navigate to a section — Chats, Courses/the add-course hub, or the world
  /// map — setting [section] as the sole section panel while **keeping the
  /// live room and the right column** — so navigating between sections changes
  /// which panel is focused instead of tearing the open chat down ("move to the
  /// world and keep the chat"; see `routing.instructions.md`). Pass `null` for
  /// the world map (no section panel). The section sits to the left of the room
  /// so a list/detail reads left-to-right. Set [keepRoom] false for a focused
  /// full-bleed flow (the add-course hub) that should not float a chat over it.
  /// Always emits the world path `/` — section identity rides entirely in the
  /// token, never a path segment (a joined course is `openCourseSection`, which
  /// also sets the `?c=` context this helper does not touch).
  /// [clearRight] (single-column callers): drop the right list too — on one
  /// column a rail section and a right panel are peers in the same slot, so
  /// navigating to a section closes an open analytics/settings panel instead
  /// of leaving it stale behind the sheet (the mirror of [setRight]'s
  /// `closeSections`).
  static String setSection(
    Uri current,
    PanelToken? section, {
    bool keepRoom = true,
    bool clearRight = false,
  }) {
    final lists = parseOpenPanels(current);
    final left = <PanelToken>[
      ?section,
      if (keepRoom) ...lists.left.where((t) => t.type == PanelTypesEnum.room),
    ];
    // Carry the course context forward: context (`?c=`) is independent of
    // panels and changes only when a new course is chosen or the World control
    // resets it — never by switching sections (see routing.instructions.md).
    final parts = <String>[
      ?_courseContext(current),
      if (left.isNotEmpty) 'left=${left.map((t) => t.encode()).join(',')}',
      if (!clearRight && lists.right.isNotEmpty)
        'right=${lists.right.map((t) => t.encode()).join(',')}',
    ];
    return WorkspaceQuery.location(PRoutes.world, parts);
  }

  /// The raw `c=<spaceid>` course-context segment of [current]'s query, or
  /// null. Context is scope state, independent of which panels are open, so
  /// the section/close helpers carry it forward verbatim. See
  /// `routing.instructions.md`.
  static String? _courseContext(Uri current) {
    for (final p in current.query.split('&')) {
      if (p.startsWith('c=')) return p;
    }
    return null;
  }

  /// Clear the entire workspace — every panel in both columns — and return to
  /// the world map (home). The World control is the one deliberate "reveal the
  /// full map" action; unlike a section navigation it carries nothing forward
  /// (see [preserveOpenPanels], which does not re-attach companions onto home).
  /// See `routing.instructions.md`.
  static String clearAll() => PRoutes.world;

  /// Add [token] to the `right` list (deduped). [atStart] places it to the left
  /// of the rest — a detail blooming left of its summary.
  static String openRight(
    Uri current,
    PanelToken token, {
    bool atStart = false,
  }) => _mutate(current, 'right', (tokens) => _add(tokens, token, atStart));

  static String closeLeft(Uri current, PanelToken token) =>
      _mutate(current, 'left', (tokens) => _remove(tokens, token));

  /// Close the open left room panel [token], dropping only it — unless it is
  /// a session the course card opened ([RoomTokenParam.fromCourseCard]) and
  /// the column's only panel. The session took the card's place, so the card
  /// takes it back, over the surviving `?c=` and on the Mission riding
  /// `?mission=` (routing.instructions.md → Closing a panel: X or back arrow;
  /// #9632).
  static String closeLeftRoom(Uri current, PanelToken token) {
    final param = token.param;
    final reopensCourseCard =
        param is RoomTokenParam &&
        param.fromCourseCard &&
        activeSpaceIdFor(current) != null &&
        parseOpenPanels(current).left.every((t) => t == token);
    return reopensCourseCard
        ? setLeft(current, const [CoursePanelToken()])
        : closeLeft(current, token);
  }

  /// Close a *section* left panel (a course, the chat list, the add-course
  /// wizard), dropping its token while **keeping the map filter** and the rest of
  /// the workspace. Closing a course card therefore leaves `?c=<id>` in
  /// place — the map stays course-scoped (its pins visible) with the card gone;
  /// scope is reset only by the World control or by choosing a different course,
  /// never by closing a panel (see `routing.instructions.md`). A `room` is only
  /// ever a token, so it just drops its own token via [closeLeft].
  static String closeSection(Uri current, PanelToken token) {
    final lists = parseOpenPanels(current);
    // Drop only this token, nothing else: closing a panel drops its token and
    // nothing else (routing.instructions.md → Panels are independent). A
    // course card's management page
    // (`coursepage`) therefore stays open when the card closes, exactly as the
    // chat list's `room` child stays when the list closes; both read on from the
    // surviving `?c=` scope / their own id. (A coursepage left with no
    // course scoped at all is shed by route_facts, not here.)
    final left = lists.left.where((t) => t != token).toList();
    // Preserve unrelated one-shot query the way closeLeft/_mutate already do —
    // recompute only c/left/right and carry the rest forward. Critically this
    // keeps `?activity=`/`?launch=`/`?roomid=` (a launching or running activity
    // renders as the center canvas, independent of the course card), so closing
    // the course no longer unmounts/aborts the activity (#7111). The scope
    // (`?c=`) is re-added below, so drop it from the carried set to avoid a dupe.
    final rest = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(rest, {'c', 'left', 'right'});
    final parts = <String>[
      ?_courseContext(current),
      if (left.isNotEmpty) 'left=${left.map((t) => t.encode()).join(',')}',
      if (lists.right.isNotEmpty)
        'right=${lists.right.map((t) => t.encode()).join(',')}',
      ...rest,
    ];
    return WorkspaceQuery.location(PRoutes.world, parts);
  }

  static String closeRight(Uri current, PanelToken token) =>
      _mutate(current, 'right', (tokens) => _remove(tokens, token));

  /// Replace the whole `right` list. Used when switching the analytics metric:
  /// the cluster drops the other analytics/detail tokens and seats one summary.
  ///
  /// [closeSections] (single-column callers): also drop the left SECTION
  /// tokens — on one column the right panel takes the section's slot, so
  /// closing the panel must reveal the map, not a stale sheet. A live
  /// `room`/`session` is kept (see [_leftSections]).
  static String setRight(
    Uri current,
    List<PanelToken> tokens, {
    bool closeSections = false,
  }) {
    final next = _mutate(current, 'right', (_) => tokens);
    if (!closeSections) return next;
    return _mutate(
      Uri.parse(next),
      'left',
      (left) => left.where((t) => !t.type.isLeftSection).toList(),
    );
  }

  /// Push a deeper page into a `pushable` panel's own token param (the panel's
  /// param IS its page path): settings menu→page→leaf, a course card→details/
  /// invite, a room→members/search. Replaces that panel's token with the
  /// deeper-page token, keeping every other panel. A null/empty [page] is the
  /// panel's root. See `routing.instructions.md`.
  static String pushPage(Uri current, PanelToken token) {
    final col = token.type.def.column == PanelColumn.right ? 'right' : 'left';
    return _mutate(current, col, (tokens) {
      // Replace in place: list order is the allocator's entry order, so a
      // panel keeps its layout slot when pushing or popping its own pages —
      // popping a master with its detail open must not reorder the two.
      final index = tokens.indexWhere((t) => t.type == token.type);
      if (index == -1) return [...tokens, token];
      final next = [...tokens];
      next[index] = token;
      return next;
    });
  }

  /// Pop one page level off a pushable panel (its back arrow): a `a/b` page
  /// returns to `a`; a top-level page returns to the panel's root.
  static String popPage(Uri current, PanelToken token) {
    final popped = token.popped;
    if (popped != null) {
      return pushPage(current, popped);
    }

    final col = token.type.def.column == PanelColumn.right ? 'right' : 'left';
    return _mutate(current, col, (tokens) => _remove(tokens, token));
  }

  /// Open the settings/profile MENU as the right-column master (page null/empty),
  /// or a settings PAGE as its detail beside the menu. The `settings` menu master
  /// is kept (or seated) first and the page appended after it — master-first
  /// canonical order — so they coexist when width allows (the renderer blooms
  /// the page left of the edge menu) and fold to a push when not. A `/`-path
  /// page is a leaf (its own back pops it). Opening Settings also drops any open
  /// analytics-family panel so the two don't clutter the right column together
  /// (#7109). See `routing.instructions.md`.
  /// [closeSections] mirrors [setRight]'s flag for single-column callers.
  ///
  /// [seatMenu] false opens the page ALONE — for a shortcut that jumps straight
  /// to one page rather than drilling in from the menu (the cluster's language
  /// flag → learning settings, #7961): the learner asked for that one page, so
  /// seating a menu they didn't open puts a second panel on screen and turns
  /// the page's narrow-screen close into a back arrow. An already-open menu is
  /// still kept — the flag declines to seat one, it never closes one.
  static String openSettings(
    Uri current, {
    String? page,
    String? planId,
    String? roomId,
    bool closeSections = false,
    bool seatMenu = true,
  }) {
    final String next;
    if (page == null || page.isEmpty) {
      next = _mutate(current, 'right', (tokens) {
        final result = tokens
            .where((t) => !t.type.isSettingsPanel && !t.type.isAnalyticsPanel)
            .toList();
        result.add(const SettingsPanelToken());
        return result;
      });
    } else {
      final detail = SettingsPagePanelToken(
        SettingsTokenParam(subpage: page, planId: planId, roomId: roomId),
      );
      next = _mutate(current, 'right', (tokens) {
        final result = tokens
            .where(
              (t) =>
                  t.type != PanelTypesEnum.settingspage &&
                  !t.type.isAnalyticsPanel,
            )
            .toList();
        if (seatMenu && !result.any((t) => t.type == PanelTypesEnum.settings)) {
          result.insert(0, const SettingsPanelToken());
        }
        result.add(detail);
        return result;
      });
    }
    if (!closeSections) return next;
    return _mutate(
      Uri.parse(next),
      'left',
      (left) => left.where((t) => !t.type.isLeftSection).toList(),
    );
  }

  /// The room id of the course whose "Managed by" settings page is open in
  /// [current], or null.
  static String? openManagedRoomId(Uri current) => parseOpenPanels(current)
      .right
      .whereType<SettingsPagePanelToken>()
      .map((t) => t.param)
      .where((p) => p?.subpage == SettingsTokenParam.managedPage)
      .map((p) => p?.roomId)
      .firstOrNull;

  /// Close the settings/profile MENU master, dropping only the `settings`
  /// token — closing a panel drops its token and nothing else
  /// (routing.instructions.md → Panels are independent), the same rule
  /// [closeSection] documents for the
  /// course family. An open `settingspage` detail therefore survives a menu
  /// close exactly as a `coursepage` survives its `course` card closing: the
  /// page keeps rendering (it reads its own identity from its token param, not
  /// from the menu), just without its master beside it. The page's own close
  /// still drops it via [closeRight]/[settingsBack] (#7493).
  static String closeSettings(Uri current) => _mutate(
    current,
    'right',
    (tokens) => _remove(tokens, const SettingsPanelToken()),
  );

  /// The settings panel's back: a leaf (`a/b`) pops to its parent page; a
  /// top-level page returns to the menu (drops the page detail, menu remains).
  static String settingsBack(Uri current, String page) {
    final param = SettingsTokenParam(subpage: page);
    if (param.isPushed) {
      final popped = param.poppedParam;
      if (popped is SettingsTokenParam) {
        return openSettings(current, page: popped.subpage);
      }
    }
    return closeRight(current, SettingsPagePanelToken(param));
  }

  static String openAddCourse(Uri current) =>
      setSection(current, AddCoursePanelToken());

  /// The preview of course [spaceId] for a learner who is not in it: the
  /// browse flow's preview page, with the course context (`?c=`, and the
  /// Mission picked in it) cleared — a course the learner is not in cannot
  /// scope the workspace (routing.instructions.md § The course context).
  static String openCoursePreview(Uri current, String spaceId) {
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {'c', 'mission'});
    return openAddCoursePage(
      Uri.parse(WorkspaceQuery.location(PRoutes.world, parts)),
      AddCourseSubpageEnum.browse,
      previewRoomId: spaceId,
    );
  }

  static String openAddCoursePage(
    Uri current,
    AddCourseSubpageEnum page, {
    String? initialLanguageFilter,
    bool? allLanguagesFilter,
    String? previewRoomId,
    CourseAccessFilter? accessFilter,
    LanguageLevelTypeEnum? levelFilter,
    bool allLevelsFilter = false,
    String? createCourseId,
    bool showNewCourseInvitePage = false,
    String? privateCourseJoinCode,
  }) {
    final matchingTypePanel = parseOpenPanels(current).left
        .where((t) => t is AddCoursePagePanelToken && t.param?.subpage == page)
        .whereType<AddCoursePagePanelToken>();

    final carriedLanguageFilter =
        matchingTypePanel.firstOrNull?.param?.initialLanguageFilter;

    final carriedAllLanguagesFilter =
        matchingTypePanel.firstOrNull?.param?.allLanguagesFilter;

    final carriedAccessFilter =
        matchingTypePanel.firstOrNull?.param?.accessFilter;

    // A null level means every level, so a caller clearing the level says
    // so with [allLevelsFilter], as it does for the language.
    final carriedLevelFilter = allLevelsFilter
        ? null
        : matchingTypePanel.firstOrNull?.param?.levelFilter;

    return _mutate(
      current,
      'left',
      (_) => [
        AddCoursePanelToken(),
        AddCoursePagePanelToken(
          AddCoursePageTokenParam(
            subpage: page,
            initialLanguageFilter:
                initialLanguageFilter ?? carriedLanguageFilter,
            allLanguagesFilter:
                allLanguagesFilter ?? carriedAllLanguagesFilter ?? false,
            previewRoomId: previewRoomId,
            accessFilter:
                accessFilter ?? carriedAccessFilter ?? CourseAccessFilter.all,
            levelFilter: levelFilter ?? carriedLevelFilter,
            createCourseId: createCourseId,
            showNewCourseInvitePage: showNewCourseInvitePage,
            privateCourseJoinCode: privateCourseJoinCode,
          ),
        ),
      ],
    );
  }

  static List<PanelToken> _add(
    List<PanelToken> tokens,
    PanelToken token,
    bool atStart,
  ) {
    final next = tokens.where((t) => t != token).toList();
    if (atStart) {
      next.insert(0, token);
    } else {
      next.add(token);
    }
    return next;
  }

  static List<PanelToken> _remove(List<PanelToken> tokens, PanelToken token) =>
      tokens.where((t) => t != token).toList();

  static String _mutate(
    Uri current,
    String key,
    List<PanelToken> Function(List<PanelToken>) transform,
  ) {
    final lists = parseOpenPanels(current);
    final next = transform(key == 'left' ? lists.left : lists.right);

    // Keep every other query param exactly as it appears (raw), and replace only
    // this key's segment with the freshly encoded token list.
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {key});
    if (next.isNotEmpty) {
      parts.add('$key=${next.map((t) => t.encode()).join(',')}');
    }
    return WorkspaceQuery.location(current.path, parts);
  }

  /// Like [_mutate] but rewrites BOTH the `left` and `right` lists in one go,
  /// for cross-column moves (the shared detail slot: a left `session` and a
  /// right vocab/grammar detail are mutually exclusive). Every other query param
  /// (notably the `m` map filter) is preserved verbatim.
  static String _mutateBoth(
    Uri current,
    List<PanelToken> Function(List<PanelToken>) leftTransform,
    List<PanelToken> Function(List<PanelToken>) rightTransform,
  ) {
    final lists = parseOpenPanels(current);
    final left = leftTransform(lists.left);
    final right = rightTransform(lists.right);
    final parts = WorkspaceQuery.parts(current.query);
    WorkspaceQuery.removeKeys(parts, {'left', 'right'});
    if (left.isNotEmpty) {
      parts.add('left=${left.map((t) => t.encode()).join(',')}');
    }
    if (right.isNotEmpty) {
      parts.add('right=${right.map((t) => t.encode()).join(',')}');
    }
    return WorkspaceQuery.location(current.path, parts);
  }

  static String openAnalytics(
    Uri current, {
    ProgressIndicatorEnum? subpage,
    bool closeSections = false,
  }) => setRight(current, [
    AnalyticsPanelToken(
      AnalyticsTokenParam(subpage: subpage ?? ProgressIndicatorEnum.wordsUsed),
    ),
  ], closeSections: closeSections);

  static String openBlockedVocabList(Uri current) => pushPage(
    current,
    const AnalyticsPanelToken(
      AnalyticsTokenParam(
        subpage: ProgressIndicatorEnum.wordsUsed,
        deleted: true,
      ),
    ),
  );

  static String closeConstructDetail(Uri current, ConstructTypeEnum view) =>
      setRight(current, [
        AnalyticsPanelToken(
          AnalyticsTokenParam.parse(
            view == ConstructTypeEnum.vocab ? 'vocab' : 'grammar',
          ),
        ),
      ]);

  static String closeCoursePage(Uri current, RoomSubpageEnum page) => _mutate(
    current,
    'left',
    (tokens) => tokens.where((t) {
      if (t.type != PanelTypesEnum.coursepage) return true;
      final param = t.param;
      if (param is! RoomSubpageTokenParam) return true;
      return param.subpage != page;
    }).toList(),
  );

  static String openArchivedRoom(Uri current, String roomId) => openLeft(
    current,
    ArchivedRoomPanelToken(RoomTokenParam(id: shortRoomId(roomId))),
  );
}
