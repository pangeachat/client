import 'package:flutter/widgets.dart';

/// Whether the platform asks for reduced motion.
///
/// Android's "Remove animations" and the web's prefers-reduced-motion arrive
/// through [MediaQuery.disableAnimationsOf]. iOS Reduce Motion does not: Flutter
/// reports it only as an accessibility feature. Read both.
///
/// Do not fold iOS Reduce Motion into the app's root [MediaQuery] instead:
/// [Image] pauses animated GIFs when `disableAnimations` is set, and a learner
/// who turns on Reduce Motion still expects to see their GIFs play.
///
/// A widget that reads this in a build depends on [MediaQuery], so it rebuilds
/// when the first setting changes, but not when iOS Reduce Motion changes. Use
/// [ReduceMotionState] to follow both.
bool reduceMotionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .reduceMotion;

/// Gives a [State] the [reduceMotion] getter and rebuilds it when the
/// platform's accessibility features change, so it goes still, or moves
/// again, as soon as the learner turns iOS Reduce Motion on or off.
mixin ReduceMotionState<T extends StatefulWidget> on State<T> {
  late final _AccessibilityObserver _observer = _AccessibilityObserver(
    _onAccessibilityFeaturesChanged,
  );

  /// Whether to hold still: see [reduceMotionOf].
  bool get reduceMotion => reduceMotionOf(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_observer);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_observer);
    super.dispose();
  }

  void _onAccessibilityFeaturesChanged() {
    if (mounted) didChangeReduceMotion();
  }

  /// Called when the platform's accessibility features change. Rebuilds by
  /// default; override to also stop or start something outside the build.
  @protected
  void didChangeReduceMotion() => setState(() {});
}

class _AccessibilityObserver with WidgetsBindingObserver {
  final VoidCallback onChange;

  _AccessibilityObserver(this.onChange);

  @override
  void didChangeAccessibilityFeatures() => onChange();
}
