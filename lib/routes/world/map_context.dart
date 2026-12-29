import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';

/// What the persistent world map is currently scoped to (world_v2 "Map
/// content, context & filtering"). World shows all content; a selected
/// course scopes the map to that course's content. Set by the shell from
/// the active route; the map listens and re-renders + refits the camera.
@immutable
sealed class MapContext {
  const MapContext();
}

class WorldMapContext extends MapContext {
  const WorldMapContext();

  @override
  bool operator ==(Object other) => other is WorldMapContext;

  @override
  int get hashCode => 0;
}

/// Scoped to one course plan — only that course's content shows. [spaceId] is
/// the joined course space the scope came from, when there is one: two joined
/// courses can share a plan, and the sessions a course-scoped map may show are
/// the ones THAT space lists (#9026), so the plan id alone cannot name it.
class CourseMapContext extends MapContext {
  final String coursePlanId;
  final String? spaceId;

  /// The Mission picked in the URL (`?mission=`), or null for the course's
  /// current Mission. The map shows only that Mission's activities.
  final String? missionId;

  const CourseMapContext(this.coursePlanId, {this.spaceId, this.missionId});

  /// The Mission the map shows, given this course's resolved [progress]:
  /// [missionId] when it is one of the course's Missions, else the course's
  /// current (anchor) Mission — so a stale or filtered-out `?mission=` lands
  /// on the same Mission the course page's stars fall back to.
  ///
  /// A course in another language than the learner's resolves no progress, yet
  /// its stars still switch (#9784), so without [progress] the Mission is
  /// read from the course's [outline] the way the course page reads it: the
  /// picked one, else the one the class is on at [now], else the first. Null
  /// when neither has landed yet.
  ///
  /// [savedCompleted] is the Missions the progress saved for that course
  /// leaves complete, when there is a saved record: the course opens on the
  /// first it leaves unfinished, as the course page does.
  String? selectedMissionIn(
    QuestProgress? progress, {
    CourseLoOutline? outline,
    DateTime? now,
    Set<String>? savedCompleted,
  }) {
    final picked = missionId;
    if (progress != null) {
      if (picked != null && progress.rollup.containsKey(picked)) return picked;
      return progress.anchorMissionId;
    }
    if (outline == null) return null;
    // Only a Mission with an activity is shown, as in the resolver's rollup.
    final shown = [
      for (final id in outline.orderedLoIds)
        if (outline.activityIdsByLo[id]?.isNotEmpty ?? false) id,
    ];
    if (shown.isEmpty) return null;
    if (picked != null && shown.contains(picked)) return picked;
    final opening = CourseLoOutline.openingIndexWithoutProgress(
      [for (final id in shown) outline.dueAtByLo[id]],
      now ?? DateTime.now(),
      completed: savedCompleted == null
          ? null
          : [for (final id in shown) savedCompleted.contains(id)],
    );
    // A course its saved progress leaves finished has no Mission to show,
    // as a finished course with resolved progress has none.
    return opening == null ? null : shown[opening];
  }

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is CourseMapContext &&
      other.coursePlanId == coursePlanId &&
      other.spaceId == spaceId &&
      other.missionId == missionId;

  @override
  int get hashCode =>
      Object.hash(runtimeType, coursePlanId, spaceId, missionId);
}

/// Scoped to a course plan the learner is PREVIEWING from the add-course flow
/// (#7826). Pins scope like [CourseMapContext]; on top of that the map
/// auto-fits the course's activities on scope-in, shows the "Course preview"
/// banner, and keeps pins inert. [roomId] is the previewed course's room (its
/// SHORT id, as the URL spells it); null for a plan picked in "Start my own".
class CoursePreviewMapContext extends CourseMapContext {
  final String? roomId;

  const CoursePreviewMapContext(super.coursePlanId, {this.roomId});

  /// The previewed course's own list (client#9848); none for a plan.
  CourseListRules get listRules =>
      CoursePreviewPlans.rulesFor(roomId) ?? CourseListRules.none;

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is CoursePreviewMapContext &&
      other.roomId == roomId;

  @override
  int get hashCode => Object.hash(super.hashCode, roomId);
}

/// The browse-preview's room → plan-uuid resolution (#7826), with the
/// course's own list from the same room preview (client#9848). The
/// own flow's plan id rides the URL, but the browse preview only knows its
/// room id until the room summary lands — the page publishes the resolved
/// uuid here (which also sets the live context), and the shell reads it on
/// later rebuilds. Keyed by the SHORT room id (the token param's spelling).
abstract class CoursePreviewPlans {
  static final Map<String, String> _planIdByShortRoomId = {};
  static final Map<String, CourseListRules> _rulesByShortRoomId = {};

  static String? planIdFor(String? shortRoomId) =>
      _planIdByShortRoomId[shortRoomId];

  static CourseListRules? rulesFor(String? shortRoomId) =>
      _rulesByShortRoomId[shortRoomId];

  static void publish(
    String shortRoomId,
    String planId, {
    CourseListRules rules = CourseListRules.none,
  }) {
    _planIdByShortRoomId[shortRoomId] = planId;
    _rulesByShortRoomId[shortRoomId] = rules;
    MapContextController.set(
      CoursePreviewMapContext(planId, roomId: shortRoomId),
    );
  }

  static void clear(String shortRoomId) {
    _planIdByShortRoomId.remove(shortRoomId);
    _rulesByShortRoomId.remove(shortRoomId);
  }
}

/// App-wide singleton the shell writes and the persistent map reads. The
/// scope is resolved once, from the URL, and published idempotently: a scope
/// read from two places, or resolved in two asynchronous steps, makes the map
/// flip between world and course or glide twice, and re-publishing an
/// unchanged value must never re-fit the camera.
abstract class MapContextController {
  static final ValueNotifier<MapContext> notifier = ValueNotifier<MapContext>(
    const WorldMapContext(),
  );

  static void set(MapContext context) {
    if (notifier.value != context) notifier.value = context;
  }
}

/// The deliberate "bring the camera to my selection" request — the focus
/// button on the activity plan page and the course card header (#7616).
/// Selecting an activity or course only PANS the camera (the automatic zoom
/// was jarring — #7496, #7616); this button is the one path that zooms: in on
/// a focused activity's pin, or to fit a course's activities. A one-shot tick
/// the persistent map listens to; fired with no map alive it does nothing.
abstract class MapCameraFocusRequests {
  static final ValueNotifier<int> notifier = ValueNotifier<int>(0);

  static void request() => notifier.value++;
}

/// How tall the activity plan's mobile CTA area is at the minimized rest, as
/// the start page measures it. The shell sizes the sheet's minimized rest from
/// it, so buttons that stack or wrap onto a second line still fit. See
/// activity-start-page.instructions.md.
abstract class ActivitySheetCtaHeight {
  /// One button with its padding: the height before the page has measured.
  static const double defaultHeight = 56.0;

  static final ValueNotifier<double> notifier = ValueNotifier<double>(
    defaultHeight,
  );

  static void set(double height) {
    if ((notifier.value - height).abs() > 0.5) notifier.value = height;
  }

  /// The cavity handle, the start page's app bar, and its credit row: what the
  /// minimized sheet holds above the CTA area. An estimate, so a sliver of
  /// the content may peek below the buttons — preferred to snapping the sheet
  /// to a content boundary.
  static const double _aboveCta = 144.0;

  /// The tallest minimized rest, so a very tall CTA area (a very large text
  /// size) clips rather than covering the map. The minimized sheet therefore
  /// grows to fit its buttons only up to this cap (an open question in
  /// activity-start-page.instructions.md).
  static const double maxSheetHeight = 360.0;

  /// The minimized sheet height that fits a CTA area [ctaHeight] tall.
  static double minimizedSheetHeight(double ctaHeight) =>
      (_aboveCta + ctaHeight).clamp(_aboveCta + defaultHeight, maxSheetHeight);
}

/// Whether the activity plan's mobile sheet is at its FULL rest. At full the
/// sheet grows over the top analytics bar, so the shell hides the bar (its
/// band is reclaimed for the sheet's height). Set by the nav cavity for the
/// activity only — false for every other cavity and when nothing is open.
/// Phones only: the wide web panel has no maximize, so the analytics cluster
/// stays beside the card (activity-start-page.instructions.md, "The sheet and
/// its container").
abstract class ActivitySheetFull {
  static final ValueNotifier<bool> notifier = ValueNotifier<bool>(false);

  static void set({required bool value}) {
    if (notifier.value != value) notifier.value = value;
  }
}
