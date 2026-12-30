import 'package:flutter/widgets.dart';

/// Whether the learner is looking at the app on this device: the app is in
/// front, which the lifecycle reports as resumed. A phone showing its
/// notification shade or app switcher is inactive, and an app whose state is
/// not yet known is not counted as in front. Web: app_in_front_web.dart.
bool appIsInFront() =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
