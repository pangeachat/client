import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// The ONE reporter for a course outline that failed during a rebuild — passed
/// as [JoinedObjectiveCache.rebuildFromJoinedCourses]'s `onError` by every
/// surface that rebuilds (the world map's pins manager and the course panel's
/// progression resolve).
///
/// Shared rather than written per call site because the two are not
/// independent: they use the SAME throttle key, so exactly one of them reports
/// per course room per session — whichever surface the learner opens first.
/// Two copies of this callback therefore don't produce two consistent reports,
/// they produce one report whose severity depends on a race. That is what
/// happened: #8094 taught the map to report a missing quest at `warning` and
/// never reached the resolver's copy, which kept falling through to
/// [PangeaHttpException.severityOf]'s `default:` and re-severitizing a benign
/// condition to `error` (#8470).
///
/// Throttled to one report per course room per app session: a course that
/// persistently fails re-fails on every rebuild — the map's self-heal retry,
/// each course-panel open — and each repeat carries no new signal (#8083).
/// Keyed per course ROOM, not per quest: two rooms of one quest can fail
/// independently; [questId] keeps orphaned-quest reports diagnosable.
/// [MissingQuestException] is not reported here at all — the repo owns that
/// report at the fetch (see the skip below), so this reporter covers the
/// failures that are NOT a confirmed 404.
///
/// Returns whether this call actually reported (false when the key is already
/// spent) — the seam the budget test asserts on. Passed straight into the
/// `void`-typed `onError` slot; the future is fire-and-forget there, as it was
/// when both call sites inlined [ErrorHandler.logErrorOnce] themselves.
///
/// A [RateLimitedException] is never reported here: the repo that returned it
/// already reported the suppression once for this pause activation
/// ([RateLimitPause.reportSuppressionOnce], client#8507). Reporting it again
/// per course room would multiply one suppression event by however many
/// joined courses race the rebuild — exactly the volume this function's
/// per-room throttle exists to prevent for every other error.
///
/// The course progress check (`CourseProgressWriter`) reads outlines too and
/// reports through here for the same skips, under its own [keyPrefix] and
/// [tags]: its failure skips a record write, not a rebuild, and sharing the
/// rebuilds' key hid it whenever a surface had already reported the course
/// (#9681).
Future<bool> reportCourseOutlineFailure(
  String roomId,
  String questId,
  Object error,
  StackTrace stack, {
  String keyPrefix = 'course-outline-resolve',
  Map<String, String>? tags,
}) {
  if (error is RateLimitedException) return Future.value(false);
  // A missing quest is reported by the repo itself — once per quest id per
  // session at the actual fetch (`quest-plan-404:<id>`), with real fetches
  // capped by the persisted removed verdict (QuestRepo.removedQuests). It is
  // the same already-reported rule as RateLimitedException above: reporting it
  // again here, per course room per session, was the residual CLIENT-EFH /
  // CLIENT-CY3 volume — every new session's first rebuild re-reported every
  // dead quest (#8691).
  if (error is MissingQuestException) return Future.value(false);
  // A new course has no list until its creator's app saves it, so a rebuild
  // can meet a healthy course without one. The course page reports a list
  // that is still not there after its wait (client#9828).
  // silent-ok: the course page reports it, after the list's arrival wait
  if (error is CourseListUnreadableException) return Future.value(false);
  return ErrorHandler.logErrorOnce(
    key: '$keyPrefix:$roomId',
    e: error,
    s: stack,
    data: {'courseRoomId': roomId, 'questId': questId},
    level: courseOutlineErrorLevel(error),
    tags: tags,
  );
}

/// Holds the learner's joined-course quest outlines: each course's ordered
/// learning-objective sequence and the activities that satisfy each objective.
/// World-map relevance banding resolves these ordered [outlines] (plus the
/// learner's per-activity stars) into a [ProgressionResolution] via [resolution]
/// — the shared next-Mission gradient the Priority matrix ranks toward (see
/// world-map.instructions.md and quests.instructions.md). [ids] is the flattened
/// objective-id set, used only to detect a cache that resolved nothing.
///
/// Rebuilt wholesale on course join/leave — the simplest invalidation, and the
/// set is small. Resolution is injectable so the rebuild is unit-testable
/// without Matrix or the network.
class JoinedObjectiveCache {
  List<CourseLoOutline> _outlines = const [];
  Set<String> _ids = const {};

  /// The ordered per-course outlines that feed the progression resolver. Empty
  /// until the first [rebuild] completes.
  List<CourseLoOutline> get outlines => _outlines;

  /// The flattened, deduped objective-id set across all joined courses. Used to
  /// detect a cache that resolved nothing (so the rebuild can self-heal).
  Set<String> get ids => _ids;

  /// Resolve the shared [ProgressionResolution] for the world map's relevance
  /// band from the cached [outlines] and the learner's activity XP per
  /// activity ([xpByActivity], `Client.userXpByActivity`). [extraOutlines]
  /// adds in-scope outlines the learner hasn't joined — e.g. a course-scoped
  /// map ranks toward the viewed course's next Mission even before it's
  /// joined. Pure and cheap; the controller calls it where the inputs change
  /// (course join/leave, an XP update), not per frame.
  ///
  /// [inScope] keeps only the courses whose progress counts — the app passes
  /// [CourseLanguageScope.courseInTargetLanguage], so a course in another
  /// language resolves no progress at all rather than its goals without its XP
  /// (#9559). Null resolves every outline. [recordedByCourse] is the
  /// learner's progress record per joined course, which keeps a recorded
  /// completion complete.
  ProgressionResolution resolution(
    Map<String, int> xpByActivity, {
    Iterable<CourseLoOutline> extraOutlines = const [],
    Map<String, int> practiceXpByLemma = const {},
    Map<String, Map<String, CanDoProgress>> recordedByCourse = const {},
    bool Function(String courseId)? inScope,
  }) => resolveProgression(
    outlines: [
      for (final outline in [..._outlines, ...extraOutlines])
        if (inScope?.call(outline.courseId) ?? true) outline,
    ],
    xpByActivity: xpByActivity,
    practiceXpByLemma: practiceXpByLemma,
    recordedByCourse: recordedByCourse,
  );

  /// [starsByActivity] with each course's shown activities credited across
  /// their copies, for the pins the map draws by activity id. Raw stars are
  /// kept for every other activity; a credited one takes the larger of its own
  /// and the credited sum, across the in-scope courses.
  Map<String, int> creditedStars(
    Map<String, int> starsByActivity, {
    Iterable<CourseLoOutline> extraOutlines = const [],
  }) {
    var out = starsByActivity;
    for (final outline in [..._outlines, ...extraOutlines]) {
      if (outline.credit.isEmpty) continue;
      final overlaid = outline.credit.overlayOn(starsByActivity);
      if (identical(out, starsByActivity)) out = {...starsByActivity};
      for (final entry in overlaid.entries) {
        if (entry.value > (out[entry.key] ?? 0)) out[entry.key] = entry.value;
      }
    }
    return out;
  }

  /// Rebuild from the joined courses' quest outlines. [outlineOf] resolves a
  /// course key to its outline (defaults to the v3 quest read layer, which
  /// treats the key as a quest uuid; [rebuildFromJoinedCourses] keys by course
  /// room id instead — see #8087); [xpToCompleteOf] supplies the per-course
  /// teacher override (defaults to the standard threshold). A course that fails
  /// to resolve is skipped (rather than failing the whole set) and reported to
  /// [onError] — it must NOT be swallowed silently: a dropped course
  /// contributes no objective ids, and a fully empty cache blanks relevance
  /// banding and fail-opens the progression gate with no visible signal.
  /// [onError] is injectable so the rebuild stays unit-testable without
  /// Matrix, the network, or Sentry.
  Future<void> rebuild(
    List<String> courseKeys, {
    Future<CourseLoOutline> Function(String key)? outlineOf,
    int Function(String key)? xpToCompleteOf,
    void Function(String key, Object error, StackTrace stack)? onError,
  }) async {
    final resolve = outlineOf ?? _outlineFromQuest;
    final next = <CourseLoOutline>[];
    await Future.wait(
      courseKeys.map((key) async {
        try {
          final o = await resolve(key);
          next.add(
            CourseLoOutline(
              // The key the caller asked for, not the resolved outline's own
              // id: this is the key the course panel scopes its rollup by.
              courseId: key,
              // The resolved outline's quest identity survives the re-key so
              // the world-map band can dedupe a quest joined in two rooms.
              questId: o.questId,
              orderedLoIds: o.orderedLoIds,
              activityIdsByLo: o.activityIdsByLo,
              lemmasByLo: o.lemmasByLo,
              xpToComplete:
                  xpToCompleteOf?.call(key) ?? kDefaultXpToCompleteObjective,
              credit: o.credit,
              dueAtByLo: o.dueAtByLo,
            ),
          );
        } catch (e, s) {
          // Skip a course that won't resolve; the rest still band and gate. But
          // report it — a silently-empty cache is exactly how banding and the
          // gate go dark unnoticed.
          onError?.call(key, e, s);
        }
      }),
    );
    _outlines = next;
    _ids = {for (final o in next) ...o.orderedLoIds};
  }

  /// [rebuild] from the client's joined courses — each course room with its
  /// quest uuid, its own Can-Do list and its XP-per-Mission override. The
  /// single home for that mapping: the world map's pins
  /// manager and the course panel's star display both rebuild through here, so
  /// every surface resolves identical outlines. Each course's own list is
  /// applied as a pure copy per course (never to the shared quest-outline
  /// cache), so two courses sharing a quest can restrict differently.
  ///
  /// Keyed by course ROOM id, not quest uuid: one quest launched into two
  /// rooms is two courses, and uuid keys collapsed them to a single entry
  /// (last room won), crossing their star totals (#8087).
  ///
  /// [onlyRoomId] builds from that one joined course instead of all of them.
  Future<void> rebuildFromJoinedCourses(
    Client client, {
    String? onlyRoomId,
    void Function(
      String roomId,
      String questId,
      Object error,
      StackTrace stack,
    )?
    onError,
  }) {
    final rooms = client.joinedCourseRooms
        .where((room) => onlyRoomId == null || room.id == onlyRoomId)
        .toList();
    final questIdByRoom = <String, String>{
      for (final room in rooms) room.id: room.coursePlan!.uuid,
    };
    final modes = <String, TeacherModeModel>{
      for (final room in rooms) room.id: room.teacherMode,
    };
    final rules = <String, CourseListRules>{
      for (final room in rooms) room.id: room.courseListRules,
    };
    return rebuild(
      questIdByRoom.keys.toList(),
      // A joined member's outline read carries the course room id, so the
      // quest owner's private activities are included (membership-verified
      // server-side; pangeachat/.github activities.instructions.md
      // § Ownership, visibility, and removal).
      outlineOf: (roomId) => _outlineFromQuest(
        questIdByRoom[roomId]!,
        rules: rules[roomId] ?? CourseListRules.none,
        courseRoomId: roomId,
      ),
      xpToCompleteOf: (roomId) =>
          modes[roomId]?.xpToCompleteObjective ?? kDefaultXpToCompleteObjective,
      onError: onError == null
          ? null
          : (roomId, e, s) => onError(roomId, questIdByRoom[roomId]!, e, s),
    );
  }

  static Future<CourseLoOutline> _outlineFromQuest(
    String uuid, {
    required CourseListRules rules,
    String? courseRoomId,
  }) async {
    // A course with no list it can read has no Can-Dos to place (client#9828).
    if (rules.problem case final problem?) {
      throw CourseListUnreadableException(
        problem: problem,
        roomId: courseRoomId,
        questId: uuid,
      );
    }
    final outlineResult = await QuestRepo.outline(
      uuid,
      courseRoomId: courseRoomId,
      courseLoIds: rules.missions?.allLoIds ?? const {},
      copyRevision: rules.revision,
    );
    final outline = outlineResult.result;
    if (outline == null) {
      throw (outlineResult.error ?? MissingQuestException());
    }
    return outline.forRules(rules).toCourseLoOutline();
  }
}
