import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Android's Back button and gesture. Whatever is on top closes first: a
/// full-screen call, then what the router handles, such as a dialog or a
/// message's toolbar, then a card over the page. After that Back undoes the
/// learner's last move, and with none left it leaves the app.
class WorkspaceBackButtonDispatcher extends RootBackButtonDispatcher {
  final GoRouter _router;

  WorkspaceBackButtonDispatcher(this._router) {
    _router.routeInformationProvider.addListener(_onRequested);
    _router.routerDelegate.addListener(_onArrived);
  }

  void _onRequested() {
    if (_router.routeInformationProvider.value.state case RouteInformationState(
      type: NavigatingType.replace,
    )) {
      BackSteps.instance.skipCurrent();
    }
  }

  /// Nothing on a page outside the workspace, such as signing in, leads back
  /// into it.
  void _onArrived() {
    if (_router.routerDelegate.currentConfiguration.uri.path != PRoutes.world) {
      BackSteps.instance.clear();
    }
  }

  @override
  Future<bool> didPopRoute() async {
    final call = MatrixState.pangeaController.matrixState.activeCall.value;
    if (call != null && call.fullscreen) {
      call.minimize();
      return true;
    }
    if (await super.didPopRoute()) return true;
    if (MatrixState.pAnyState.dismissOverlay()) return true;
    final step = BackSteps.instance.back();
    if (step == null) return false;
    _router.go(step.toString());
    return true;
  }

  /// From Android 16, the app hears Back only while it says it will act on it.
  /// It always will: from the map it leaves by itself.
  bool onNavigationNotification(NavigationNotification _) {
    _claimBack();
    return true;
  }

  /// Android can show the app in a new window, which hasn't been told.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _claimBack();

  void _claimBack() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.detached) return;
    SystemNavigator.setFrameworkHandlesBack(true);
  }
}
