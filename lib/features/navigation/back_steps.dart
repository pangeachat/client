import 'package:collection/collection.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_practice_token.dart';
import 'package:fluffychat/features/navigation/token_params/course_details_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';

/// The screens Android's Back returns to. A browser keeps them as its history;
/// nothing else keeps them in the app.
class BackSteps {
  static final BackSteps instance = BackSteps();

  /// The open panels in the order they came to the front. The workspace keeps
  /// it, and on a phone shows only the last one.
  final List<String> paneRecency = [];

  /// The screens the learner has seen, latest last, each once.
  final List<_Screen> _steps = [];
  _Screen _current = _Screen.map();
  bool _skipsCurrent = false;

  /// The learner sees [shown] at [location]. [sessionOf] is the activity whose
  /// session is open, if any.
  void show(Uri location, List<PanelToken> shown, {String? sessionOf}) {
    final last = _current;
    final next = _current = _Screen(location, shown, [...paneRecency]);
    // Turning a tablet changes what is in view, but nobody went anywhere.
    if (location == last.location || next.looksLike(last)) return;

    if (next.isMap) {
      _steps.clear();
    } else if (next.wasUnder(last)) {
      // The learner closed something, so nothing that shows it is a step.
      final closed = last.closedBy(next);
      _steps.removeWhere((step) => step.hasAny(closed));
      final seen = _steps.indexWhere(next.looksLike);
      if (seen != -1) _steps.length = seen;
    } else {
      if (!_skipsCurrent) _steps.add(last);
      // An activity opens its running session by itself, so going back to it
      // would return here at once.
      _steps.removeWhere(
        (step) =>
            next.looksLike(step) ||
            sessionOf != null && step.activityId == sessionOf,
      );
    }
    _skipsCurrent = false;
  }

  /// The app is replacing what the learner sees, such as the page a class link
  /// opens, so it isn't a step.
  void skipCurrent() => _skipsCurrent = true;

  /// Undoes the last move. Returns where it was made from, or null when there
  /// is nothing left to undo.
  Uri? back() {
    final previous = _steps.lastIndexWhere((step) => !step.disturbsPractice);
    if (previous == -1) return null;
    _current = _steps[previous];
    _steps.length = previous;
    paneRecency
      ..clear()
      ..addAll(_current.panels);
    return _current.location;
  }

  void clear() {
    _steps.clear();
    _current = _Screen.map();
  }
}

/// A workspace location and what it showed the learner.
class _Screen {
  final Uri location;

  /// The pages in view: one on a phone, more on a tablet.
  final List<PanelToken> _shown;

  /// The open panels, in view or not, in the order they came to the front.
  final List<String> panels;

  _Screen(this.location, this._shown, this.panels);
  _Screen.map() : this(Uri(path: PRoutes.world), const [], const []);

  late final String? _course = location.queryParameters['c'];
  late final Set<Object> _pages = _shown.map(_name).toSet();
  late final Set<Object> _open = _openAt(location);

  String? get activityId => activityInfoFor(location)?.activityId;

  bool get isMap => _course == null && _shown.isEmpty;

  bool looksLike(_Screen other) =>
      other._course == _course &&
      const SetEquality<Object>().equals(other._pages, _pages);

  /// Whether closing something on [last] shows this.
  bool wasUnder(_Screen last) =>
      last._course == _course &&
      !_open.containsAll(last._pages) &&
      {
        ...last._open,
        for (final panel in parseOpenPanels(last.location).left)
          ...last._openAfterClosing(panel),
      }.containsAll(_pages);

  /// What the learner closed here to get to [next]. The app may also have
  /// closed panels that weren't in view, to make room.
  Set<Object> closedBy(_Screen next) => {
    ..._pages.difference(next._open),
    for (final page in _shown)
      if (!next.panels.contains(page.panelKey)) page.panelKey,
  };

  bool hasAny(Set<Object> closed) =>
      _open.any(closed.contains) || panels.any(closed.contains);

  /// Whether coming back here would show the answers of the running practice
  /// session, or start another in its place.
  bool get disturbsPractice {
    final practice = PracticeSessionHolder.instance;
    final type = practice.liveType;
    if (type == null) return false;
    final live = AnalyticsPracticeTokenParam(
      constructType: type,
      missionId: practice.liveMissionId,
    );
    return activeAnalyticsTabFor(location) == type.indicator ||
        _shown.any(
          (page) => page is AnalyticsPracticePanelToken && page.param != live,
        );
  }

  static Set<Object> _openAt(Uri location) {
    final panels = parseOpenPanels(location);
    return {
      for (final panel in [...panels.left, ...panels.right])
        for (PanelToken? page = panel; page != null; page = page.popped)
          _name(page),
    };
  }

  /// Closing an activity or its session can bring something else back: the
  /// course's card, or the activity that a session was viewed from.
  Set<Object> _openAfterClosing(PanelToken panel) => switch (panel) {
    ActivityPanelToken(:final param?) when param.fromJoinList => _openAt(
      Uri.parse(WorkspaceNav.closeActivitySession(location, param.activityId)),
    ),
    ActivityPanelToken() => _openAt(
      Uri.parse(
        WorkspaceNav.dropActivityOverlay(location, reopenCourseCard: true),
      ),
    ),
    RoomPanelToken() => _openAt(
      Uri.parse(WorkspaceNav.closeLeftRoom(location, panel)),
    ),
    _ => const {},
  };

  /// A page, however it was opened: without a section to scroll to, a list's
  /// filters, or where its X returns to.
  static Object _name(PanelToken page) => switch (page.param) {
    CourseDetailsTokenParam(isPushed: false) => const CoursePanelToken(),
    AddCoursePageTokenParam() => page.screenName,
    final ActivityTokenParam activity =>
      '${activity.activityId} ${activity.roomId} ${activity.launch}',
    final RoomTokenParam room =>
      '${page.panelKey} ${room.subpage} ${room.eventId}',
    _ => page,
  };
}
