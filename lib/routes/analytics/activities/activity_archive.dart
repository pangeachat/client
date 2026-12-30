import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:scroll_to_index/scroll_to_index.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/saved_analytics_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_init_error_indicator.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/objective_token.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/routes/analytics/activities/mission_tile.dart';
import 'package:fluffychat/routes/analytics/analytics_navigation_util.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/activity_star_row.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../../../config/themes.dart';
import '../../../widgets/avatar.dart';

/// One joined course's plan, for the Learning Objectives page: its room and
/// its Missions in quest order, each with the activities that satisfy it in
/// this course (pins applied, activity-less Missions dropped — the same view
/// the course page shows).
class CourseMissions {
  final Room room;
  final List<QuestObjectiveGroup> groups;

  const CourseMissions({required this.room, required this.groups});

  /// Every joined course whose outline resolves, in the client's order.
  static Future<List<CourseMissions>> load(Client client) async => [
    for (final read in await CourseMissionsLoader._readAll(client))
      read.shown(translating: false),
  ];

  /// [courses] as the page lists them: only those in the learner's current
  /// language, since XP is kept per language and another language's Missions
  /// have nothing to show (#9559), and each Mission once, from the first
  /// course that carries it.
  static List<CourseMissions> listed(List<CourseMissions> courses) {
    final seen = <String>{};
    return [
      for (final course in courses)
        if (CourseLanguageScope.courseInTargetLanguage(course.room))
          CourseMissions(
            room: course.room,
            groups: [
              for (final group in course.groups)
                if (seen.add(group.objective.id)) group,
            ],
          ),
    ];
  }

  /// The Mission page that lists a saved session of [activityId]: the first
  /// of the [listed] Missions whose activities include it, or the copy of it
  /// the course shows. Null when the page lists the session under "Other
  /// activities" instead.
  static ObjectiveTokenParam? missionPageFor(
    List<CourseMissions> listed,
    String? activityId,
  ) {
    if (activityId == null) return null;
    for (final course in listed) {
      for (final group in course.groups) {
        final shown = group.credit.canonicalOf(activityId);
        if (group.activities.any((a) => a.activityId == shown)) {
          return ObjectiveTokenParam(
            missionId: group.objective.id,
            courseId: course.room.id,
          );
        }
      }
    }
    return null;
  }
}

/// One joined course's outline as read, with what it was asked with.
class _CourseRead {
  final Room room;
  final String questId;
  final CourseListRules rules;
  QuestOutline listing;

  _CourseRead(this.room, this.questId, this.rules, this.listing);

  Future<Result<QuestOutline>> again() => QuestRepo.rereadOutline(
    questId,
    courseRoomId: room.id,
    courseLoIds: rules.missions?.allLoIds ?? const {},
    copyRevision: rules.revision,
    activityIds: rules.activityIds,
  );

  CourseMissions shown({required bool translating}) {
    return CourseMissions(
      room: room,
      groups: [
        for (final group in objectiveGroupsWithActivities(
          listing.forRules(rules).groups,
        ))
          translating && group.objective.translationPending
              ? group.withActivities(group.activities, translating: true)
              : group,
      ],
    );
  }
}

/// [CourseMissions.load] for an open page: null until the courses are read,
/// then read again while a Can-Do's translation is on its way.
class CourseMissionsLoader extends ValueNotifier<List<CourseMissions>?> {
  CourseMissionsLoader(Client client)
    : super(_lastUserId == client.userID ? _last : null) {
    _userId = client.userID;
    _load(client);
  }

  /// What the last loader showed, so the next page opens on it at once (the
  /// list, then a Can-Do's page, then the list again) and reads again behind
  /// it. Kept per account.
  static List<CourseMissions>? _last;
  static String? _lastUserId;
  String? _userId;

  List<_CourseRead> _reads = const [];
  final Map<_CourseRead, PendingTranslationReread<QuestOutline>> _rereads = {};
  bool _disposed = false;

  static Future<List<_CourseRead>> _readAll(Client client) async {
    // Together, not one after another: a learner in several courses waited
    // for each course's read in turn.
    final reads = await Future.wait([
      for (final room in client.joinedCourseRooms) _read(room),
    ]);
    return reads.nonNulls.toList();
  }

  static Future<_CourseRead?> _read(Room room) async {
    {
      final questId = room.coursePlan?.uuid;
      if (questId == null) return null;
      // Read as the course page reads it, with the course's own copy: a
      // Can-Do a teacher added is only listed when asked for.
      final rules = room.courseListRules;
      final listing = (await QuestRepo.outline(
        questId,
        courseRoomId: room.id,
        courseLoIds: rules.missions?.allLoIds ?? const {},
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      )).result;
      // silent-ok: a course whose outline fails is reported where it loads
      // (reportCourseOutlineFailure, once per room per session); this page
      // lists what resolved and leaves that course's sessions to the tail.
      if (listing == null) return null;
      return _CourseRead(room, questId, rules, listing);
    }
  }

  Future<void> _load(Client client) async {
    final reads = await _readAll(client);
    if (_disposed) return;
    _reads = reads;
    for (final read in reads) {
      _rereads[read] = PendingTranslationReread<QuestOutline>(
        read: read.again,
        pendingCount: (listing) => listing.canDosPending.length,
        onRead: (listing) {
          read.listing = listing;
          _show();
        },
      )..follow(read.listing);
    }
    _show();
  }

  void _show() {
    value = [
      for (final read in _reads)
        read.shown(translating: _rereads[read]!.isActive),
    ];
    _last = value;
    _lastUserId = _userId;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final reread in _rereads.values) {
      reread.cancel();
    }
    super.dispose();
  }
}

/// The Learning Objectives page (#9436, formerly Stars): the learner's
/// Missions across their joined courses, each a tile with its XP ring that
/// opens its detail page. Sessions outside every joined course's plan close
/// the list under "Other activities", so a learner in no course still sees
/// their record. Design:
/// activities.instructions.md, "The Learning Objectives page".
class ActivityArchive extends StatefulWidget {
  final Widget closeButton;
  const ActivityArchive({super.key, required this.closeButton});

  @override
  State<ActivityArchive> createState() => _ActivityArchiveState();
}

class _ActivityArchiveState extends State<ActivityArchive> {
  /// One per page: a new one per build would flicker the list on every
  /// analytics update.
  late final CourseMissionsLoader _courses;

  @override
  void initState() {
    super.initState();
    _courses = CourseMissionsLoader(Matrix.of(context).client);
  }

  @override
  void dispose() {
    _courses.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: Matrix.of(
        context,
      ).analyticsDataService.updateDispatcher.activityAnalyticsStream.stream,
      builder: (context, _) {
        final analyticsService = Matrix.of(context).analyticsDataService;
        final client = Matrix.of(context).client;
        // The list can rebuild while sign-out clears the account, which then
        // has no language or analytics room to read (CLIENT-FAY).
        final Room? analyticsRoom = client.isLogged()
            ? client.ownAnalyticsRoomLocalByL2
            : null;
        final archive = analyticsRoom?.archivedActivities ?? [];
        // The session open in a chat beside the list, as its end card's
        // saved line leaves it.
        final selectedRoomId = activeRoomIdFor(GoRouterState.of(context));
        final hasCourses = client.joinedCourseRooms.isNotEmpty;
        return Scaffold(
          appBar: AppBar(
            leading: Center(child: widget.closeButton),
            title: Text(
              // The same name the panel and its close button announce.
              ProgressIndicatorEnum.activities.tooltip(context),
              style: FluffyThemes.isColumnMode(context)
                  ? Theme.of(context).textTheme.titleLarge
                  : Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
            ),
            centerTitle: false,
            titleSpacing: 0,
          ),
          body: Padding(
            padding: const EdgeInsetsGeometry.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!analyticsService.hasInitError)
                  MaxWidthBody(
                    showBorder: false,
                    withScrolling: false,
                    padding: EdgeInsets.zero,
                    addVerticalPadding: false,
                    child: InstructionsInlineTooltip(
                      instructionsEnum: archive.isEmpty && !hasCourses
                          ? InstructionsEnum.noSavedActivitiesYet
                          : InstructionsEnum.activityAnalyticsList,
                      padding: const EdgeInsets.all(8.0),
                    ),
                  ),
                Expanded(
                  child: analyticsService.hasInitError
                      ? AnalyticsInitErrorIndicator(
                          reinitialize: analyticsService.reinitialize,
                        )
                      : MaxWidthBody(
                          showBorder: false,
                          withScrolling: false,
                          padding: .fromLTRB(32, 0, 32, 48),
                          addVerticalPadding: false,
                          child: ValueListenableBuilder(
                            valueListenable: _courses,
                            // Not read yet is not "in no course": listing
                            // now would put every session under "Other
                            // activities" and move them once the Can-Dos
                            // arrive.
                            builder: (context, courses, _) => ValueListenableBuilder(
                              valueListenable:
                                  QuestObjectivesLoader.sharedProgression,
                              builder: (context, progression, _) =>
                                  // Progress not resolved yet is not zero XP
                                  // either: a row would read "0 / 1,000 XP"
                                  // for a learner whose XP is only unknown.
                                  (courses == null ||
                                          !QuestObjectivesLoader
                                              .sharedProgressionReady) &&
                                      hasCourses
                                  ? Semantics(
                                      label: L10n.of(context).loadingPleaseWait,
                                      child: ListView(
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        children: [
                                          for (
                                            var i = 0;
                                            i < MissionTileSkeleton.rows;
                                            i++
                                          )
                                            const MissionTileSkeleton(),
                                        ],
                                      ),
                                    )
                                  : _ObjectiveList(
                                      courses: courses ?? const [],
                                      progression: progression,
                                      archive: archive,
                                      selectedRoomId: selectedRoomId,
                                    ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The page's list: one item per can-do across the learner's joined courses
/// in their current language, in course order — a Mission two courses share
/// is one item, read from the first — each a [MissionTile] whose tap opens
/// the Mission's page with the sessions that fed it; then the sessions no
/// joined course's plan accounts for, under "Other activities". A Mission's
/// session from a second course or another language lands there too today (an
/// open question in activities.instructions.md). The open session's row is
/// brought into view, so a learner arriving from its end card sees it.
class _ObjectiveList extends StatefulWidget {
  final List<CourseMissions> courses;
  final ProgressionResolution progression;
  final List<Room> archive;
  final String? selectedRoomId;

  const _ObjectiveList({
    required this.courses,
    required this.progression,
    required this.archive,
    required this.selectedRoomId,
  });

  @override
  State<_ObjectiveList> createState() => _ObjectiveListState();
}

class _ObjectiveListState extends State<_ObjectiveList> {
  final AutoScrollController _scroll = AutoScrollController();

  /// The row last scrolled to. Scrolling again only when it moves (the
  /// Missions above it landing) leaves a learner's own scrolling alone.
  int? _revealedIndex;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal(int? index) {
    if (index == null || index == _revealedIndex) return;
    _revealedIndex = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scroll.scrollToIndex(index, preferPosition: AutoScrollPosition.middle);
    });
  }

  @override
  Widget build(BuildContext context) {
    final courses = widget.courses;
    final progression = widget.progression;
    final archive = widget.archive;
    final selectedRoomId = widget.selectedRoomId;
    final l10n = L10n.of(context);
    final selectedMissionId = activeObjectiveDetailFor(
      GoRouterState.of(context).uri,
    );
    // Re-read on every resolution, which a language switch triggers.
    final listed = CourseMissions.listed(courses);
    final children = <Widget>[];
    for (final course in listed) {
      final quest = progression.forCourse(course.room.id);
      for (final group in course.groups) {
        final missionId = group.objective.id;
        children.add(
          MissionTile(
            group: group,
            progress: quest?.rollup[missionId],
            stars: progression.stars.starsOf(missionId),
            bestXp: progression.stars.bestXpOf(missionId),
            courseId: course.room.id,
            selected: missionId == selectedMissionId,
          ),
        );
      }
    }
    // A session whose activity serves a Mission is that Mission's, not one of
    // the "other activities" below.
    final other = [
      for (final room in archive)
        if (CourseMissions.missionPageFor(listed, room.activityId) == null)
          room,
    ];
    int? selectedIndex;
    if (other.isNotEmpty) {
      if (children.isNotEmpty) children.add(_Heading(l10n.otherActivities));
      for (final room in other) {
        final selected = room.id == selectedRoomId;
        if (selected) selectedIndex = children.length;
        children.add(
          AutoScrollTag(
            key: ValueKey(room.id),
            controller: _scroll,
            index: children.length,
            child: AnalyticsActivityItem(
              room: room,
              rovingId: room.id,
              selected: selected,
            ),
          ),
        );
      }
    }
    _reveal(selectedIndex);
    return Semantics(
      label: l10n.canDoStarListLabel(CanDoTerm.plural),
      container: true,
      // One Tab stop for the session list, arrow keys inside; Tab lands on
      // the open session (#8935).
      child: RovingFocusGroup(
        ids: [for (final room in other) room.id],
        selectedId: selectedRoomId,
        child: ListView(
          key: const PageStorageKey<String>('activity-archive'),
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          children: children,
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8.0, 16.0, 8.0, 4.0),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class AnalyticsActivityItem extends StatelessWidget {
  final Room room;
  final bool selected;

  /// This row's id in the enclosing [RovingFocusGroup]: the session list is
  /// one Tab stop, with the arrow keys moving between rows (#8935). Null for
  /// a row outside a group.
  final String? rovingId;

  const AnalyticsActivityItem({
    super.key,
    required this.room,
    this.selected = false,
    this.rovingId,
  });

  @override
  Widget build(BuildContext context) {
    final rovingId = this.rovingId;
    final focusNode = rovingId == null
        ? null
        : RovingFocusGroup.nodeOf(context, rovingId);

    final activity = room.activityPlan;
    // A v3 session's plan is hydrated through ActivityPlanRepo, so it can be
    // null (still loading, or gone from the backend) and can land with an
    // empty title. The room was named after the activity at creation, so fall
    // back to the room name rather than a blank row (#9033) — the same rung
    // the start page's archived session lands on
    // (activity-start-page.instructions.md, "When the activity can't be
    // fetched").
    final planTitle = activity?.title ?? '';
    final title = planTitle.isNotEmpty
        ? planTitle
        : room.getLocalizedDisplayname(MatrixLocals(L10n.of(context)));
    final goals = room.ownRole?.allGoals;

    final userId = room.client.userID;
    final summary = userId == null ? null : room.activitySummaryFor(userId);
    final cefrLevel = summary?.cefrLevel;

    // The level and the stats come and go together: a session with no
    // generated summary keeps its title and stars and shows neither, rather
    // than a half-filled row (activities.instructions.md, "The Learning
    // Objectives page").
    final analytics = room.activitySummaryAnalytics;
    final stats = summary == null || analytics == null || userId == null
        ? null
        // The XP is re-read as it lands, as the goal header's is.
        : ListenableBuilder(
            listenable: MissionXpCache.instance,
            builder: (context, _) => _ActivitySessionStats(
              xp: room.client.sessionXp(
                room,
                MissionXpCache.instance.creditedXpByRoom,
              ),
              vocab: analytics.uniqueConstructCountForUser(
                userId,
                ConstructTypeEnum.vocab,
              ),
              grammar: analytics.uniqueConstructCountForUser(
                userId,
                ConstructTypeEnum.morph,
              ),
              onSelectedFill: selected,
            ),
          );

    final theme = Theme.of(context);
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color: selected ? theme.colorScheme.secondaryContainer : null,
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
          clipBehavior: Clip.hardEdge,
          child: ListTile(
            focusNode: focusNode,
            visualDensity: const VisualDensity(vertical: -0.5),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: HoverBuilder(
              builder: (context, hovered) => AnimatedScale(
                duration: FluffyThemes.animationDuration,
                curve: FluffyThemes.animationCurve,
                scale: hovered ? 1.1 : 1.0,
                child: ExcludeSemantics(
                  child: Avatar(
                    borderRadius: BorderRadius.circular(4.0),
                    mxContent: room.avatar,
                    name: room.getLocalizedDisplayname(),
                  ),
                ),
              ),
            ),
            isThreeLine: stats != null,
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: goals == null && stats == null
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2.0,
                    children: [
                      if (goals != null)
                        ActivityStarRow(
                          total: goals.length,
                          earned:
                              room
                                  .orchestratorAwardedGoals
                                  .awards[room.ownAwardKey]
                                  ?.length ??
                              0,
                          iconSize: 22.0,
                        ),
                      ?stats,
                    ],
                  ),
            trailing: cefrLevel != null
                ? Semantics(
                    label: L10n.of(context).difficultyLabel(cefrLevel),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: ExcludeSemantics(
                        child: Text(
                          cefrLevel.toUpperCase(),
                          style: const TextStyle(fontSize: 14.0),
                        ),
                      ),
                    ),
                  )
                : null,
            onTap: () {
              AnalyticsNavigationUtil.navigateToAnalytics(
                context: context,
                view: ProgressIndicatorEnum.activities,
                activityRoomId: room.id,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The learner's own numbers from a saved session: the XP it paid them, the
/// session XP its end card shows (#9696), and how many distinct vocabulary
/// and grammar items they used, from the summary saved with the session. So
/// the row never disagrees with the end-of-activity card
/// (activities.instructions.md, "The Learning Objectives page"). The counts
/// are of items used, not items new to the learner: the saved summary does
/// not record which were new, and the row never shows a number the summary
/// cannot back.
class _ActivitySessionStats extends StatelessWidget {
  final int xp;
  final int vocab;
  final int grammar;

  /// Whether the row is drawn on the selected fill. The gold XP text falls
  /// below the 4.5:1 contrast floor there, so it takes the surface ink instead.
  final bool onSelectedFill;

  const _ActivitySessionStats({
    required this.xp,
    required this.vocab,
    required this.grammar,
    required this.onSelectedFill,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Wrap(
      spacing: 10.0,
      runSpacing: 2.0,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          l10n.xpAmount(xp),
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: onSelectedFill
                ? theme.colorScheme.onSurface
                : theme.pangea.gold,
          ),
        ),
        _ActivitySessionStat(
          icon: ProgressIndicatorEnum.wordsUsed.icon,
          count: vocab,
          label: l10n.vocabItemsUsed(vocab),
        ),
        _ActivitySessionStat(
          icon: ProgressIndicatorEnum.morphsUsed.icon,
          count: grammar,
          label: l10n.grammarItemsUsed(grammar),
        ),
      ],
    );
  }
}

/// One count on the stats line: the analytics bar's icon for that kind of
/// item, the number, and the spoken [label] the number alone can't carry. A
/// count of zero still shows as zero rather than dropping the stat, so the
/// rows stay aligned down the list.
class _ActivitySessionStat extends StatelessWidget {
  final IconData icon;
  final int count;
  final String label;

  const _ActivitySessionStat({
    required this.icon,
    required this.count,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3.0,
          children: [
            Icon(icon, size: 15.0, color: theme.colorScheme.onSurfaceVariant),
            Text(
              "$count",
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
