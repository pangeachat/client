import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fluffychat/pangea/common/utils/play_click_sound.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

class PressableButton extends StatefulWidget {
  final BorderRadius borderRadius;
  final double buttonHeight;
  final bool depressed;
  final Color color;
  final Widget Function(BuildContext context, bool depressed, Color shadowColor)
  builder;

  final void Function()? onPressed;
  final Stream? triggerAnimation;
  final bool playSound;

  final double colorFactor;
  final bool visible;

  /// Whether the button is itself a Tab stop. Off for a button that sits
  /// inside a control which already is one: a second stop there would do the
  /// same thing as the first.
  final bool focusable;

  const PressableButton({
    required this.borderRadius,
    required this.builder,
    required this.onPressed,
    required this.color,
    this.buttonHeight = 4,
    this.depressed = false,
    this.triggerAnimation,
    this.playSound = false,
    this.colorFactor = 0.3,
    this.visible = true,
    this.focusable = true,
    super.key,
  });

  @override
  PressableButtonState createState() => PressableButtonState();
}

class PressableButtonState extends State<PressableButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _tweenAnimation;
  Completer<void>? _animationCompleter;
  StreamSubscription? _triggerAnimationSubscription;
  final ClickPlayer clickPlayer = ClickPlayer();

  // seperate the widget's depressed state from the internal
  // state to enable animations when this changes
  bool _depressed = false;

  bool _showFocusRing = false;

  @override
  void initState() {
    super.initState();
    _depressed = widget.depressed;
    _controller = AnimationController(
      duration: const Duration(milliseconds: 100),
      vsync: this,
    );
    _tweenAnimation = Tween<double>(
      begin: 0,
      end: widget.buttonHeight,
    ).animate(_controller);

    if (!_depressed) {
      _triggerAnimationSubscription = widget.triggerAnimation?.listen((_) {
        _animationCompleter = Completer<void>();
        _animateUp();
        _animateDown();
      });
    }
  }

  @override
  void didUpdateWidget(PressableButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_depressed && !widget.depressed) {
      _controller.forward().then((_) {
        _depressed = widget.depressed;
        _controller.reverse();
      });
    } else if (!_depressed && widget.depressed) {
      _controller.forward().then((_) {
        _depressed = widget.depressed;
      });
    }
  }

  // bool get _isLightMode => Theme.of(context).brightness == Brightness.light;

  void _onTapDown(TapDownDetails? details) {
    if (_depressed) return;
    _animationCompleter = Completer<void>();
    if (!mounted) return;
    _animateUp();
  }

  void _animateUp() {
    if (_depressed || !mounted) return;
    _controller.forward().then((_) {
      _animationCompleter?.complete();
      _animationCompleter = null;
    });
  }

  Future<void> _onTapUp(TapUpDetails? details) async {
    if (_animationCompleter != null) {
      await _animationCompleter!.future;
    }
    widget.onPressed?.call();
    if (_depressed) return;
    await _animateDown();
  }

  Future<void> _animateDown() async {
    if (_animationCompleter != null) {
      await _animationCompleter!.future;
    }
    if (widget.playSound) clickPlayer.play();
    if (!kIsWeb) {
      HapticFeedback.mediumImpact();
    }
    if (mounted) _controller.reverse();
  }

  void _onTapCancel() {
    if (_depressed) return;
    if (mounted) _controller.reverse();
  }

  /// Enter or Space runs the same press-and-release a tap does.
  void _onKeyboardActivate() {
    _onTapDown(null);
    _onTapUp(null);
  }

  @override
  void dispose() {
    _controller.dispose();
    _triggerAnimationSubscription?.cancel();
    clickPlayer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The side is the button's colour mixed with black. A button that is
    // already dark has nowhere darker to go, so its side would vanish; mix
    // white in for those, and the button sits on a lighter lip.
    final sideTint = widget.color.computeLuminance() < 0.05
        ? Colors.white
        : Colors.black;
    final shadowColor = Color.alphaBlend(
      sideTint.withAlpha((255 * widget.colorFactor).round()),
      widget.color,
    );

    if (!widget.visible) {
      return widget.builder(context, _depressed, shadowColor);
    }

    return MouseRegion(
      cursor: widget.onPressed != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      // A bare GestureDetector is no Tab stop, which left the message
      // toolbar's round buttons out of reach of the keyboard (#9191).
      child: FocusableActionDetector(
        enabled: widget.focusable && widget.onPressed != null,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _onKeyboardActivate(),
          ),
          // Enter on web.
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) => _onKeyboardActivate(),
          ),
        },
        onShowFocusHighlight: (show) => setState(() => _showFocusRing = show),
        child: GestureDetector(
          onTapDown: _onTapDown,
          onTapUp: _onTapUp,
          onTapCancel: _onTapCancel,
          child: AnimatedBuilder(
            animation: _tweenAnimation,
            builder: (context, child) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: _depressed
                              ? widget.buttonHeight
                              : _tweenAnimation.value,
                        ),
                        // Two-tone and outside the edge: the button's fill is
                        // the caller's and so is what it sits on, and over
                        // the toolbar's scrim the gold ring measured 1.3:1
                        // against the scrim and 2.6:1 against the fill.
                        FocusRing(
                          shape: RoundedRectangleBorder(
                            borderRadius: widget.borderRadius,
                          ),
                          show: _showFocusRing,
                          strokeAlign: BorderSide.strokeAlignOutside,
                          twoTone: true,
                          child: Container(
                            decoration: BoxDecoration(
                              color: shadowColor,
                              borderRadius: widget.borderRadius,
                            ),
                            padding: EdgeInsets.only(
                              bottom: !_depressed
                                  ? widget.buttonHeight - _tweenAnimation.value
                                  : 0,
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: widget.borderRadius,
                              ),
                              child: widget.builder(
                                context,
                                _depressed || _tweenAnimation.value > 0,
                                shadowColor,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
