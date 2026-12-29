import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_data/analytics_updater_mixin.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/routes/analytics/activities/activity_archive.dart';
import 'package:fluffychat/routes/analytics/activities/objective_hero.dart';
import 'package:fluffychat/routes/analytics/analytics_navigation_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/start_practice.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_live_state_room_extension.dart';
import 'package:fluffychat/routes/courses/course_objectives/progress_shimmer.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A Learning Objective's detail page (#9420), opened from the
/// Learning Objectives list the way a word's page opens from the vocab list:
/// the can-do with its star and XP ring, then the activities the learner has
/// finished toward it as a scrolling row of stamped cards, then the course's
/// words for it. Read from the course it was opened from, as `_find`
/// resolves it, but for the finished activities, which come from every joined
/// course.
class ObjectiveDetailsView extends StatefulWidget {
  final String missionId;

  /// The course the page was opened from (#9559); null picks one.
  final String? courseId;
  final Widget closeButton;

  const ObjectiveDetailsView({
    required this.missionId,
    required this.closeButton,
    this.courseId,
    super.key,
  });

  @override
  State<ObjectiveDetailsView> createState() => _ObjectiveDetailsViewState();
}

// AnalyticsUpdater: the page has word chips a learner collects by tapping, and
// is reached with no chat or other page under it to show the XP they earn.
class _ObjectiveDetailsViewState extends State<ObjectiveDetailsView>
    with AnalyticsUpdater {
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

  /// [ObjectiveDetailsView.missionId]'s course and group: the course it was
  /// opened from ([ObjectiveDetailsView.courseId]) when that course carries
  /// it; else a course in the learner's current language, since progress
  /// only counts there (#9559); else the first other course that carries it;
  /// else null.
  ({CourseMissions course, QuestObjectiveGroup group})? _find(
    List<CourseMissions> courses,
  ) {
    ({CourseMissions course, QuestObjectiveGroup group})? inLanguage;
    ({CourseMissions course, QuestObjectiveGroup group})? other;
    for (final course in courses) {
      for (final group in course.groups) {
        if (group.objective.id != widget.missionId) continue;
        final found = (course: course, group: group);
        if (course.room.id == widget.courseId) return found;
        if (CourseLanguageScope.courseInTargetLanguage(course.room)) {
          inLanguage ??= found;
        }
        other ??= found;
      }
    }
    return inLanguage ?? other;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: _courses,
      // Re-read on every resolution: a language switch re-resolves, which is
      // what turns the other-language notice into the page.
      builder: (context, courses, _) => ListenableBuilder(
        listenable: Listenable.merge([
          QuestObjectivesLoader.sharedProgression,
          MissionXpCache.instance,
        ]),
        builder: (context, _) {
          final found = courses == null ? null : _find(courses);
          final inLanguage =
              found != null &&
              CourseLanguageScope.courseInTargetLanguage(found.course.room);
          return Scaffold(
            appBar: AppBar(
              leading: Center(child: widget.closeButton),
              title: Text(
                CanDoTerm.singular,
                style: FluffyThemes.isColumnMode(context)
                    ? theme.textTheme.titleLarge
                    : theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
              ),
              centerTitle: false,
              titleSpacing: 0,
              actions: [
                // The vocab and grammar pages' Practice pill (primary, icon
                // and the short label), so practice looks the same wherever
                // it starts. Not on another language's Mission: its words
                // aren't the learner's current language.
                if (inLanguage)
                  Tooltip(
                    message: l10n.practiceCanDo(CanDoTerm.singular),
                    excludeFromSemantics: true,
                    child: FilledButton.icon(
                      onPressed: () => startPractice(
                        context,
                        ConstructTypeEnum.vocab,
                        missionId: widget.missionId,
                      ),
                      icon: const Icon(Symbols.fitness_center, size: 18),
                      label: Text(
                        l10n.practice,
                        semanticsLabel: l10n.practiceCanDo(CanDoTerm.singular),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                const SizedBox(width: 8.0),
              ],
            ),
            body: StreamBuilder(
              stream: Matrix.of(context)
                  .analyticsDataService
                  .updateDispatcher
                  .activityAnalyticsStream
                  .stream,
              builder: (context, _) {
                if (courses == null) {
                  return const Center(
                    child: CircularProgressIndicator.adaptive(),
                  );
                }
                if (found == null) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Text(
                        l10n.canDoNotInYourCourses(CanDoTerm.singular),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                if (!inLanguage) {
                  return _OtherLanguageNotice(room: found.course.room);
                }
                return _ObjectiveDetailsBody(
                  courses: courses,
                  course: found.course,
                  group: found.group,
                  progression: QuestObjectivesLoader.sharedProgression.value,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Where the detail page would be, for a Mission that only a course in
/// another language holds (#9559): which language it is in and, when the
/// learner can switch to it (not their base language), the switch — the
/// same write as every other inline switch (language-switching.instructions.md,
/// "Where a switch is offered"). Once switched, the page re-resolves into the
/// Mission itself.
class _OtherLanguageNotice extends StatelessWidget {
  final Room room;

  const _OtherLanguageNotice({required this.room});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final name = CourseLanguageScope.courseLanguageName(room, l10n);
    final switchTo = CourseLanguageScope.courseSwitchLanguage(room);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16.0,
          children: [
            Icon(
              Icons.translate,
              size: 32.0,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            Text(
              l10n.canDoOtherLanguageNotice(CanDoTerm.singular, name),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            if (switchTo != null)
              FilledButton.tonal(
                onPressed: () => showFutureLoadingDialog(
                  context: context,
                  future: () => MatrixState.pangeaController.userController
                      .updateTargetLanguage(switchTo),
                ),
                child: Text(l10n.switchLanguageChipLabel(name)),
              ),
          ],
        ),
      ),
    );
  }
}

/// One finished activity: its card, and its saved sessions and XP, those of
/// its course copies included.
typedef _FinishedActivity = ({
  QuestActivity activity,
  List<Room> sessions,
  int xp,
});

class _ObjectiveDetailsBody extends StatelessWidget {
  /// Every joined course, for what the learner finished in the others.
  final List<CourseMissions> courses;
  final CourseMissions course;
  final QuestObjectiveGroup group;
  final ProgressionResolution progression;

  const _ObjectiveDetailsBody({
    required this.courses,
    required this.course,
    required this.group,
    required this.progression,
  });

  /// The learner's finished activities of this Can-Do in every course that
  /// counts toward its XP: this page's course first, each in plan order. An
  /// activity and its course copies are one, shown as the first course that
  /// lists it shows it.
  ///
  /// Finished is the one rule every stamp reads (#9559): XP from a saved
  /// session in the current language.
  List<_FinishedActivity> _finishedActivities(Client client) {
    final groups = [
      group,
      for (final course in courses)
        if (CourseLanguageScope.courseInTargetLanguage(course.room))
          for (final other in course.groups)
            if (other.objective.id == group.objective.id) other,
    ];
    final shownById = activityFamily([
      for (final group in groups)
        for (final activity in group.activities)
          ListedActivity(
            activityId: activity.activityId,
            familyIds: group.credit.familyOf(activity.activityId),
          ),
    ]);
    final idsByShown = <String, List<String>>{};
    for (final MapEntry(key: id, value: shown) in shownById.entries) {
      (idsByShown[shown] ??= []).add(id);
    }

    final xpByActivity = client.cachedXpBreakdownByActivity;
    final finished = client.finishedActivityIds;
    final sessionsByActivity = client.savedSessionsByActivity;
    return [
      for (final group in groups)
        for (final activity in group.activities)
          // Taken out as it is listed, so a second course doesn't repeat it.
          if (idsByShown.remove(activity.activityId) case final ids?
              when ids.any(finished.contains))
            (
              activity: activity,
              sessions: [for (final id in ids) ...?sessionsByActivity[id]],
              xp: ids.fold(
                0,
                (sum, id) => sum + (xpByActivity[id]?.total ?? 0),
              ),
            ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final client = Matrix.of(context).client;

    // The course's words for this objective: every suggested word across its
    // activities, once per lemma.
    final vocab = group.vocab;
    final langCode = group.activities.firstOrNull?.plan.req.targetLanguage;

    // Only what the learner has finished — the record of the objective, not
    // what they could do next (#9420 prototype). Each card wears its stamp
    // with the activity's XP, and opens the latest of its saved sessions.
    final finished = _finishedActivities(client);
    final finishedById = {
      for (final entry in finished) entry.activity.activityId: entry,
    };

    final missionId = group.objective.id;
    final progress = progression.forCourse(course.room.id)?.rollup[missionId];
    final hero = ObjectiveHero(
      statement: group.objective.objective,
      translating: group.translating,
      progress: progress,
      stars: progression.stars.starsOf(missionId),
      bestXp: progression.stars.bestXpOf(missionId),
      skillXp: progression.totals.splitOf(
        missionId,
        byRoom: MissionXpCache.instance.skillXpByRoom,
        byLemma: MissionXpCache.instance.skillXpByLemma,
      ),
    );

    return MaxWidthBody(
      maxWidth: 600.0,
      showBorder: false,
      addVerticalPadding: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 8.0, 20.0, 32.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 24.0,
          children: [
            // Shimmers until the Mission's progress and the XP it counts are
            // in, like the course page's Mission card, rather than drawing an
            // empty ring beside numbers that are about to change (#9559).
            if (progress == null || MissionXpCache.instance.loading)
              ProgressShimmer(child: hero)
            else
              hero,
            // The activity page's own word chips: its "Suggested vocab"
            // heading, and a tap opens the word card in place.
            if (vocab.isNotEmpty && langCode != null)
              ActivityVocabWidget(
                vocab: vocab,
                langCode: langCode,
                activityLangCode: langCode,
                targetId: 'objective-vocab-${group.objective.id}',
                usedVocab: null,
                roomId: null,
              ),
            _Section(
              title: l10n.canDoCompletedActivities(finished.length),
              child: finished.isEmpty
                  ? Text(
                      l10n.noCanDoActivitiesYet(CanDoTerm.singular),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  : ActivityCarousel(
                      // The learner's own history, from every course.
                      courseId: null,
                      discussionsInAnyCourse: true,
                      activities: [
                        for (final entry in finished) entry.activity,
                      ],
                      onTap: (activity) =>
                          AnalyticsNavigationUtil.navigateToAnalytics(
                            context: context,
                            view: ProgressIndicatorEnum.activities,
                            activityRoomId: finishedById[activity.activityId]!
                                .sessions
                                .reduce(
                                  (a, b) =>
                                      b.latestEventReceivedTime.isAfter(
                                        a.latestEventReceivedTime,
                                      )
                                      ? b
                                      : a,
                                )
                                .id,
                          ),
                      xpByActivity: (id) => finishedById[id]!.xp,
                      timesCompletedByActivity: (id) =>
                          finishedById[id]!.sessions.length,
                      liveStateByActivity: (_) => noActivityLiveState,
                      availableParticipants: null,
                    ),
            ),
            _Section(
              title: l10n.canDoIncludedIn,
              child: Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: [
                  // The course the page was opened from, then every other
                  // joined course that carries this Can-Do.
                  _CourseLink(room: course.room, missionId: missionId),
                  for (final other in courses)
                    if (other.room.id != course.room.id &&
                        other.groups.any((g) => g.objective.id == missionId))
                      _CourseLink(room: other.room, missionId: missionId),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The course this objective's page reads from, as a link back to it — on
/// the course page with this Mission picked.
class _CourseLink extends StatelessWidget {
  final Room room;
  final String missionId;

  const _CourseLink({required this.room, required this.missionId});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = room.getLocalizedDisplayname(MatrixLocals(L10n.of(context)));
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(999.0),
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          onTap: () {
            final uri = GoRouterState.of(context).uri;
            context.go(
              WorkspaceNav.selectMission(
                Uri.parse(WorkspaceNav.openCourse(uri, room.id)),
                missionId,
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4.0, 4.0, 10.0, 4.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8.0,
              children: [
                ExcludeSemantics(
                  child: Avatar(
                    mxContent: room.avatar,
                    name: name,
                    size: 24.0,
                    borderRadius: BorderRadius.circular(6.0),
                  ),
                ),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18.0,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final Widget child;

  const _Section({required this.title, required this.child});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10.0,
    children: [
      Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
      ),
      child,
    ],
  );
}
