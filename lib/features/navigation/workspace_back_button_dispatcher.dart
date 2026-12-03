import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Android's Back button and gesture. Whatever is open on top closes first:
/// the router handles a dialog or a message's toolbar, then comes a card over
/// the page. After that Back undoes the learner's last move, and with none left
/// it leaves the app.
class WorkspaceBackButtonDispatcher extends RootBackButtonDispatcher {
  final GoRouter _router;
  final BackSteps _steps = BackSteps();
  bool _routerCanPop = false;

  WorkspaceBackButtonDispatcher(this._router) {
    _router.routeInformationProvider.addListener(_onRequested);
    _router.routerDelegate.addListener(_onArrived);
  }

  /// The app replaces a location that was only a way in, such as a class link.
  void _onRequested() {
    final requested = _router.routeInformationProvider.value;
    if (requested.state case RouteInformationState(
      type: NavigatingType.replace,
    )) {
      _steps.replaceWith(requested.uri);
    }
  }

  void _onArrived() {
    _steps.moveTo(_router.routerDelegate.currentConfiguration.uri);
    _claimBack();
  }

  @override
  Future<bool> didPopRoute() async {
    if (await super.didPopRoute()) return true;
    if (MatrixState.pAnyState.dismissOverlay()) return true;
    final step = _steps.back();
    if (step == null) return false;
    _router.go(step.toString());
    return true;
  }

  /// Android can show the app in a new window, which hasn't been told.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _claimBack();

  bool onNavigationNotification(NavigationNotification notification) {
    _routerCanPop = notification.canHandlePop;
    _claimBack();
    return true;
  }

  /// From Android 16, the app hears Back only while it has said it will act on
  /// it. [WidgetsApp] says so for the router alone.
  void _claimBack() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.detached) return;
    SystemNavigator.setFrameworkHandlesBack(_routerCanPop || _steps.canGoBack);
  }
}
