import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/support/report/counted_hold.dart';
import 'package:fluffychat/features/support/report/held_element.dart';
import 'package:fluffychat/features/support/report/lasting_holds.dart';
import 'package:fluffychat/features/support/report/raw_press_watch.dart';
import 'package:fluffychat/features/support/report/report_hold_indicator.dart';
import 'package:fluffychat/features/support/report/report_issue_dialog.dart';
import 'package:fluffychat/features/support/report/screen_picture.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Starts a report when the user holds still for three seconds on any part of
/// any screen (report-an-issue.instructions.md).
///
/// It wraps the whole app once and only watches the press, so whatever is
/// under the finger works as it does without it. When the report starts, the
/// press is taken away from what is under the finger: lifting it afterwards
/// must not also tap the button the user is reporting.
class ReportHoldDetector extends StatefulWidget {
  final GoRouter router;

  /// Whether a hold may start a report now. Read as each press begins, with a
  /// context inside the app's [Matrix].
  final bool Function(BuildContext context) isEnabled;

  /// Opens the report on a picture of the screen, null when none could be
  /// taken. Tests replace it.
  final Future<void> Function(GoRouter router, Uint8List? picture) onReport;

  final Widget child;

  const ReportHoldDetector({
    required this.router,
    required this.isEnabled,
    required this.child,
    this.onReport = ReportIssueDialog.showForScreen,
    super.key,
  });

  /// How long a hold lasts before the report starts.
  static const Duration holdTime = Duration(seconds: 3);

  /// When the hold starts to show that it is counting: after the app's own
  /// long presses have answered, so an ordinary one never flashes it.
  static const Duration showCountAfter = Duration(seconds: 1);

  @override
  State<ReportHoldDetector> createState() => _ReportHoldDetectorState();
}

class _ReportHoldDetectorState extends State<ReportHoldDetector> {
  final GlobalKey _screenKey = GlobalKey();

  /// The hold to show the count for, null while nothing is counting.
  final ValueNotifier<CountedHold?> _counted = ValueNotifier(null);

  /// The fingers and mice pressing now: the pointer of each device. Kept by
  /// device, so a mouse whose release never arrived counts once, not as a
  /// second finger from then on.
  final Map<int, int> _down = {};
  PointerDownEvent? _press;
  HeldElement? _held;
  Timer? _timer;

  /// Set while the hold goes on although the app has cancelled its press.
  RawPressWatch? _watch;
  bool _isReporting = false;

  @override
  void dispose() {
    _timer?.cancel();
    _watch?.stop();
    _counted.dispose();
    super.dispose();
  }

  RenderRepaintBoundary? get _screen =>
      _screenKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;

  void _onDown(PointerDownEvent event) {
    _down[event.device] = event.pointer;
    // A second finger is a zoom, not a hold.
    if (_down.length > 1) return _stop();
    if (_isReporting ||
        ReportIssueDialog.isOpen ||
        event.buttons != kPrimaryButton ||
        !widget.isEnabled(context)) {
      return;
    }
    final screen = _screen;
    if (screen == null) return;
    _press = event;
    // Found now: a long press on the way can open a menu over it.
    _held = HeldElement.find(screen, event.localPosition);
    _timer = Timer(ReportHoldDetector.showCountAfter, _showCount);
  }

  void _onMove(PointerMoveEvent event) {
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    if ((event.position - press.position).distance > kTouchSlop) _stop();
  }

  void _onEnd(PointerEvent event) {
    // By pointer: a cancel made by the app does not carry the device.
    _down.removeWhere((_, pointer) => pointer == event.pointer);
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    // What the device reports has a time. Without one it is the app that
    // cancelled the press, for a menu that opened, and the finger is still
    // down.
    if (event is PointerCancelEvent && event.timeStamp == Duration.zero) {
      _watch ??= RawPressWatch(press, View.of(context).devicePixelRatio, _stop);
    } else {
      _stop();
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _watch?.stop();
    _watch = null;
    _press = null;
    _held = null;
    _counted.value = null;
  }

  void _showCount() {
    final press = _press;
    final screen = _screen;
    if (press == null || screen == null) return _stop();
    if (LastingHolds.isClaimed(press.pointer)) return _stop();
    _counted.value = CountedHold(
      finger: press.localPosition,
      held: _held?.bounds,
    );
    _timer = Timer(
      ReportHoldDetector.holdTime - ReportHoldDetector.showCountAfter,
      _start,
    );
  }

  Future<void> _start() async {
    final press = _press;
    final screen = _screen;
    if (press == null || screen == null) return _stop();
    if (LastingHolds.isClaimed(press.pointer)) return _stop();
    final held = _held?.bounds;
    final hasOpenedMenu = _watch != null;
    _stop();
    _isReporting = true;
    try {
      GestureBinding.instance.cancelPointer(press.pointer);
      unawaited(HapticFeedback.mediumImpact());
      final picture = await _takePicture(screen, held, press.localPosition);
      if (hasOpenedMenu) _closeMenu();
      if (mounted) await widget.onReport(widget.router, picture);
    } finally {
      _isReporting = false;
    }
  }

  /// The menu the hold opened on the way. It is in the picture, and would be
  /// left open over the support chat.
  void _closeMenu() {
    var isTop = true;
    widget.router.routerDelegate.navigatorKey.currentState?.popUntil((route) {
      final isMenu = isTop && route is PopupRoute;
      isTop = false;
      return !isMenu;
    });
  }

  /// Null when the picture failed: the report still opens without one.
  Future<Uint8List?> _takePicture(
    RenderRepaintBoundary screen,
    Rect? held,
    Offset finger,
  ) async {
    try {
      return await ScreenPicture.take(
        screen: screen,
        devicePixelRatio: View.of(context).devicePixelRatio,
        held: held,
        finger: finger,
        outline: Theme.of(context).colorScheme.error,
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'reason': 'report picture'});
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: _onEnd,
    onPointerCancel: _onEnd,
    child: Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _screenKey, child: widget.child),
        // Outside the boundary, so it is never in the picture.
        ReportHoldIndicator(
          hold: _counted,
          duration:
              ReportHoldDetector.holdTime - ReportHoldDetector.showCountAfter,
        ),
      ],
    ),
  );
}
