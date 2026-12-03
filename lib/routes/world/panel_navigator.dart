import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';

/// A panel's own [Navigator]. It keeps the panel's overlays and dialogs inside
/// the panel instead of over the whole app.
///
/// The router offers Android's Back key to its own navigators only, so
/// [NavigatorPopHandler] hands it on to this one. Without that, Back left the
/// app while a message's toolbar was open.
class PanelNavigator extends StatelessWidget {
  final GlobalKey navigatorKey;
  final WidgetBuilder builder;

  const PanelNavigator({
    super.key,
    required this.navigatorKey,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) => NavigatorPopHandler(
    onPopWithResult: (_) => Navigator.maybePop(navigatorKey.currentContext!),
    child: Navigator(
      key: navigatorKey,
      // A fresh one per build is safe: the navigator swaps its observers.
      observers: [OpenDialogs.instance.observer()],
      onGenerateRoute: (_) => MaterialPageRoute(builder: builder),
    ),
  );
}
