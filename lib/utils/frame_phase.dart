import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Keeps work that rebuilds another widget out of the frame being drawn.
class FramePhase {
  /// Runs [action] now outside a frame, and once the current frame ends
  /// inside one. Mid-frame, as in a `dispose` during an unmount, the widget
  /// tree is locked, and rebuilding another widget there throws.
  static void runOutsideFrame(VoidCallback action) {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      action();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => action());
  }
}
