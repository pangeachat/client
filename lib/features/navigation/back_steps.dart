import 'package:collection/collection.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';

/// The moves that Android's Back can undo. A browser keeps them as its history;
/// nothing else keeps them in the app.
class BackSteps {
  /// Where the learner has been, latest last, each place once.
  final List<_Place> _steps = [];
  _Place _current = _Place(Uri(path: PRoutes.world));

  /// Where Back goes. A step that already had everything open now could only
  /// open more, so it isn't one.
  _Place? get _previous => _steps.lastWhereOrNull(
    (step) => !step.open.containsAll(_current.open) && !step.hasPracticeAnswers,
  );

  bool get canGoBack => _previous != null;

  /// The learner moved to [location].
  void moveTo(Uri location) {
    final last = _current;
    final next = _current = _Place(location);
    final opened = next.open.difference(last.open);
    final closed = last.open.difference(next.open);
    final visited = _steps.indexWhere(
      (step) => const SetEquality<Object>().equals(step.open, next.open),
    );
    if (visited != -1) {
      // The learner went back without pressing Back.
      _steps.length = visited;
    } else if (opened.every(
      // Closing an activity can bring its course's card back.
      (panel) => closed.isNotEmpty && panel == const CoursePanelToken(),
    )) {
      // Closing adds no step, and what it closed stays closed.
      _steps.removeWhere((step) => step.open.any(closed.contains));
    } else if (!last.leadsIntoSession ||
        !opened.any((panel) => panel is RoomPanelToken)) {
      _steps.add(last);
    }
  }

  /// The app corrected where the learner is. That adds no step.
  void replaceWith(Uri location) => _current = _Place(location);

  /// Undoes the last move. Returns where it was made from, or null when there
  /// is nothing left to undo.
  Uri? back() {
    final previous = _previous;
    if (previous == null) return null;
    _steps.length = _steps.indexOf(previous);
    _current = previous;
    return previous.location;
  }
}

/// A workspace location and what is open there.
class _Place {
  final Uri location;

  /// Anywhere outside the workspace, such as a sign-in page, counts as the map.
  _Place(Uri location)
    : location = location.path == PRoutes.world
          ? location
          : Uri(path: PRoutes.world);

  /// The course in scope, and every panel.
  late final Set<Object> open = {?location.queryParameters['c'], ..._panels};

  /// Every panel with each page pushed inside it. The course card is one panel,
  /// whichever section it was opened on.
  Iterable<PanelToken> get _panels sync* {
    final panels = parseOpenPanels(location);
    for (final panel in [...panels.left, ...panels.right]) {
      for (PanelToken? page = panel; page != null; page = page.popped) {
        yield page.type == PanelTypesEnum.course && page.popped == null
            ? const CoursePanelToken()
            : page;
      }
    }
  }

  /// Picking a role or waiting for players. Going back here from the session
  /// would start another one, or open the same one again by itself.
  bool get leadsIntoSession {
    final activity = activityInfoFor(location);
    return activity != null && (activity.launch || activity.roomId != null);
  }

  /// The words or grammar of the running practice session, where a learner
  /// could look up its answers.
  bool get hasPracticeAnswers {
    final practicing = PracticeSessionHolder.instance.liveType?.indicator;
    return practicing != null && activeAnalyticsTabFor(location) == practicing;
  }
}
