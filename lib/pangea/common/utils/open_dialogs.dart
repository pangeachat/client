import 'dart:async';

import 'package:flutter/widgets.dart';

/// Whether a dialog (any popup route: a dialog, a bottom sheet) is open on any
/// of the app's navigators, so a prompt that arrives on its own can wait its
/// turn instead of opening on top of one.
///
/// The app has several navigators: the router's root, the workspace shell's,
/// and the panels' own (a chat, a practice page). A dialog or sheet opens on
/// the nearest one unless it asks for the root, so each navigator registers
/// its own [observer], and all of them report here.
class OpenDialogs extends ChangeNotifier {
  OpenDialogs._();

  static final OpenDialogs instance = OpenDialogs._();

  final Set<Route<dynamic>> _open = {};

  bool get any => _open.isNotEmpty;

  /// A fresh observer for one navigator: an observer attaches to only one.
  NavigatorObserver observer() => _DialogTracker(this);

  void _opened(Route<dynamic> route) {
    if (route is! PopupRoute) return;
    _open.add(route);
    // A navigator torn down with a dialog still open never pops it, but it
    // disposes it, which completes the route: closed either way.
    route.completed.whenComplete(() => _closed(route));
    _changed();
  }

  void _closed(Route<dynamic>? route) {
    if (route == null || !_open.remove(route)) return;
    _changed();
  }

  // Not inside the navigator's own push or pop: a listener that opens the
  // next dialog would otherwise push while the navigator is locked.
  void _changed() => scheduleMicrotask(notifyListeners);

  @visibleForTesting
  void reset() => _open.clear();

  /// Whether [observer] reports here (one made by [OpenDialogs.observer]).
  @visibleForTesting
  static bool tracks(NavigatorObserver observer) => observer is _DialogTracker;
}

class _DialogTracker extends NavigatorObserver {
  final OpenDialogs _dialogs;

  _DialogTracker(this._dialogs);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _dialogs._opened(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _dialogs._closed(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _dialogs._closed(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _dialogs._closed(oldRoute);
    if (newRoute != null) _dialogs._opened(newRoute);
  }
}
