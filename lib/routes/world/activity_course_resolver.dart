import 'package:async/async.dart' show Result;
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// Resolves which of the user's joined course spaces an activity belongs
/// to. Used to share new activity sessions into matching course spaces
/// and to scope completion lookups for the world-map popup.
/// The eligible course matches for an activity, plus whether the match
/// computation was COMPLETE — i.e. every joined course's eligibility was
/// actually determined. A course whose quest can't be resolved (network/parse
/// failure) leaves [complete] false, so a lone surviving match is NOT mistaken
/// for a confident unique pin.
typedef CourseMatches = ({List<Room> matches, bool complete});

class ActivityCourseResolver {
  /// The genuinely-pinned course-space id for an activity opened WITHOUT a
  /// selected course: the single eligible match, or null when the choice is
  /// ambiguous (0 or >1 matches) OR the match set is INCOMPLETE. Never an
  /// arbitrary `firstOrNull` pick, and never a lone survivor of a batch where
  /// another course's eligibility couldn't be resolved — either would
  /// mis-attribute the session's `source_course_id`, so anything short of a
  /// confident single match is left UNSCOPED.
  static String? unambiguousCourseId(CourseMatches matches) =>
      matches.complete && matches.matches.length == 1
      ? matches.matches.single.id
      : null;

  /// Whether a course reading [outline] through its [rules] lists the
  /// activity: exactly when its course page shows it, from its own Can-Do
  /// list ([QuestOutlineForCourse.forRules]; quests.instructions.md, "Which
  /// activities a Can-Do shows"). So an activity the course hid or never
  /// picked, or one under a removed Can-Do, is not this course's, and one
  /// under a Can-Do the teacher added is.
  static bool listsActivity(
    QuestOutline outline,
    CourseListRules rules,
    String activityId,
  ) => outline
      .forRules(rules)
      .groups
      .any((group) => group.activities.any((a) => a.activityId == activityId));

  /// The one Can-Do a new session of the activity counts toward (#10087): the
  /// one it was opened from ([openedFromCanDoId]) if the activity is tied to
  /// it, else the first [course] lists it under, else the first it is tied to.
  /// Null when it is tied to none; an error when that can't be told now.
  ///
  /// A course's own outline answers for what it lists, from memory once the
  /// course has loaded, so only an activity started outside a course, or one
  /// its course doesn't list, is asked for.
  static Future<Result<String?>> sessionCanDo(
    String activityId, {
    Room? course,
    String? openedFromCanDoId,
  }) async {
    final questId = course?.coursePlan?.uuid;
    if (course != null && questId != null) {
      final rules = course.courseListRules;
      final outline = (await QuestRepo.outline(
        questId,
        courseRoomId: course.id,
        courseLoIds: rules.missions?.allLoIds ?? const {},
        copyRevision: rules.revision,
        activityIds: rules.activityIds,
      )).result;
      bool has(QuestObjectiveGroup group) =>
          group.activities.any((a) => a.activityId == activityId);
      final listed = [
        // Everything tied to the Can-Do, shown by this course or not.
        ...?outline?.groups.where((g) => g.objective.id == openedFromCanDoId),
        ...?outline?.addedGroups.where(
          (g) => g.objective.id == openedFromCanDoId,
        ),
        ...?outline?.forRules(rules).groups,
      ].firstWhereOrNull(has);
      if (listed != null) return Result.value(listed.objective.id);
      // Whether the course lists it is unknown, not no.
      if (outline == null) return Result.error('course outline not read');
      if (rules.problem != null) {
        return Result.error('course has no Can-Do list it can read');
      }
    }
    final refs = await QuestRepo.activityLearningObjectiveRefs(activityId);
    final tiedTo = refs.result;
    if (tiedTo == null) return Result.error(refs.error ?? 'refs not read');
    return Result.value(
      tiedTo.contains(openedFromCanDoId)
          ? openedFromCanDoId
          : tiedTo.firstOrNull,
    );
  }

  /// Joined course spaces the activity is **eligible** for: those whose
  /// course page shows it ([listsActivity]), at a matching target language
  /// ([activityL2], region-insensitive, e.g. `es` matches `es-MX`; null skips
  /// the L2 check).
  ///
  /// Each course's outline is read with the arguments its course page and the
  /// map's joined-course cache use, so it is usually already in memory once
  /// the map has loaded, and a read in flight is shared.
  static Future<CourseMatches> matchingCourseSpaces(
    Client client,
    String activityId,
    String? activityL2,
  ) async {
    final spaces = client.rooms
        .where(
          (room) =>
              room.isSpace &&
              room.membership == Membership.join &&
              room.coursePlan != null,
        )
        .toList();
    // No joined courses at all — a definitively complete (empty) answer.
    if (spaces.isEmpty) return (matches: const <Room>[], complete: true);
    // Known offline, so no server can answer, and the activity panel would
    // hold its spinner for the reads' whole wait (#9883).
    if (ConnectionStatusController.instance.deviceOffline) {
      return (matches: const <Room>[], complete: false);
    }

    String short(String code) => code.split('-').first.toLowerCase();

    final matching = <Room>[];
    // Flipped false the moment ANY course's eligibility can't be determined
    // (its outline didn't resolve). Single-threaded event loop, so concurrent
    // closures mutating this is safe.
    var complete = true;
    await Future.wait(
      spaces.map((space) async {
        try {
          final rules = space.courseListRules;
          // A course with no list it can read shows nothing until one is
          // saved, so what it lists is unknown, not "none of this".
          if (rules.problem != null) {
            complete = false;
            return;
          }
          final outlineResult = await QuestRepo.outline(
            space.coursePlan!.uuid,
            courseRoomId: space.id,
            courseLoIds: rules.missions?.allLoIds ?? const {},
            copyRevision: rules.revision,
            activityIds: rules.activityIds,
          );
          final outline = outlineResult.result;
          if (outline == null) {
            // Eligibility unknown for this course — the match set is
            // incomplete. The repo has already reported the failed read.
            complete = false;
            return;
          }

          if (activityL2 != null &&
              short(outline.quest.targetLanguage) != short(activityL2)) {
            return;
          }
          if (listsActivity(outline, rules, activityId)) {
            matching.add(space);
          }
        } catch (e, s) {
          // A course whose quest can't be resolved has UNKNOWN eligibility, not
          // "no match": mark the set incomplete so a lone survivor isn't pinned.
          complete = false;
          // The outline read reports its own failures and returns a result,
          // so a throw here is a bug past the read. Swallowed here, it never
          // reaches the callers' own reports; one per course and error type,
          // since every activity opened asks again.
          ErrorHandler.logErrorOnce(
            key: 'activity-course-resolver:${space.id}:${e.runtimeType}',
            e: e,
            s: s,
            data: {'courseRoomId': space.id, 'activityId': activityId},
          );
        }
      }),
    );
    return (matches: matching, complete: complete);
  }
}
