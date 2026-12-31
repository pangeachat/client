import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import 'package:fluffychat/features/support/report/lasting_holds.dart';

/// How a press on the microphone ended.
enum RecordingPressEnd {
  /// A short press: the recording carries on hands-free.
  tapped,

  /// A hold that was let go.
  released,

  /// The learner slid left to cancel.
  slidAway,

  /// The system took the press, as a phone does to show a question.
  lost,
}

/// Follows one press on the microphone until it ends, wherever it moves and
/// whatever is drawn under it meanwhile.
class RecordingPress {
  RecordingPress(this._down, {required this.onEnded}) {
    LastingHolds.claim(_down.pointer);
    _holdTimer = Timer(kLongPressTimeout, () => isHold.value = true);
    GestureBinding.instance.pointerRouter.addRoute(_down.pointer, _onEvent);
  }

  /// How far left the press must slide to cancel.
  static const double slideDistance = 96;

  final PointerDownEvent _down;

  /// Fired once. Not fired after [dispose].
  final ValueChanged<RecordingPressEnd> onEnded;

  /// Whether the press has lasted long enough to be a hold.
  final ValueNotifier<bool> isHold = ValueNotifier(false);

  /// How close the press is to canceling, 0 to 1.
  final ValueNotifier<double> slide = ValueNotifier(0);

  late final Timer _holdTimer;
  bool _isOver = false;

  void _onEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final distance = _down.position.dx - event.position.dx;
      slide.value = (distance / slideDistance).clamp(0, 1);
      if (slide.value == 1) _end(RecordingPressEnd.slidAway);
    } else if (event is PointerUpEvent) {
      // The events' own times: a busy app can deliver them late.
      final held = event.timeStamp - _down.timeStamp;
      _end(
        held >= kLongPressTimeout
            ? RecordingPressEnd.released
            : RecordingPressEnd.tapped,
      );
    } else if (event is PointerCancelEvent) {
      _end(RecordingPressEnd.lost);
    }
  }

  void _end(RecordingPressEnd end) {
    _stopFollowing();
    onEnded(end);
  }

  void _stopFollowing() {
    if (_isOver) return;
    _isOver = true;
    LastingHolds.release(_down.pointer);
    _holdTimer.cancel();
    GestureBinding.instance.pointerRouter.removeRoute(_down.pointer, _onEvent);
  }

  void dispose() {
    _stopFollowing();
    isHold.dispose();
    slide.dispose();
  }
}
