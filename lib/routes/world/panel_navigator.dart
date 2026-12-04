import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';

/// A panel's own [Navigator]. It keeps the panel's overlays and dialogs inside
/// the panel instead of over the whole app.
///
/// The router offers Android's Back key to its own navigators only, so
/// [NavigatorPopHandler] hands it on to this one. Without that, Back left the
/// app while a message's toolbar was open.
class PanelNavigator extends StatefulWidget {
  final WidgetBuilder builder;

  /// [key] is global, so the layout can move the panel with what it has open.
  /// It belongs here, not on the [Navigator], so that the handler moves too.
  const PanelNavigator({required GlobalKey super.key, required this.builder});

  @override
  State<PanelNavigator> createState() => _PanelNavigatorState();
}

class _PanelNavigatorState extends State<PanelNavigator> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _dialogs = OpenDialogs.instance.observer();

  @override
  Widget build(BuildContext context) => NavigatorPopHandler(
    onPopWithResult: (_) => _navigatorKey.currentState!.maybePop(),
    child: Navigator(
      key: _navigatorKey,
      observers: [_dialogs],
      onGenerateRoute: (_) => MaterialPageRoute(builder: widget.builder),
    ),
  );
}
