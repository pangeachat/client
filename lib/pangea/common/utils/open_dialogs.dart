import 'dart:async';

import 'package:flutter/widgets.dart';

/// Whether a dialog (any popup route: a dialog, a bottom sheet) is open on the
/// app's root navigator, so a prompt that arrives on its own can wait its turn
/// instead of opening on top of one. Registered on the router.
class OpenDialogs extends NavigatorObserver with ChangeNotifier {
  OpenDialogs._();

  static final OpenDialogs instance = OpenDialogs._();

  int _open = 0;

  bool get any => _open > 0;

  void _changed(int by) {
    _open = (_open + by).clamp(0, 1 << 30);
    // Not inside the navigator's own push or pop: a listener that opens the
    // next dialog would otherwise push while the navigator is locked.
    scheduleMicrotask(notifyListeners);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _changed(1);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _changed(-1);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _changed(-1);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _changed(
      (newRoute is PopupRoute ? 1 : 0) - (oldRoute is PopupRoute ? 1 : 0),
    );
  }

  @visibleForTesting
  void reset() => _open = 0;
}
