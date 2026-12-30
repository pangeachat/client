import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/overlay/overlay_keyboard_modal.dart';
import 'package:fluffychat/features/tutorials/tutorial_constants.dart';
import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_state_machine.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_tooltip_container_widget.dart';
import 'package:fluffychat/features/tutorials/tutorial_tooltip_widget.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';

class TutorialOverlayWidget extends StatefulWidget {
  final TutorialOverlayState model;

  /// The running sequence's catalog identity: whether its cards carry the
  /// sequence-wide Skip control. Null for an uncatalogued sequence.
  final TutorialSequenceKind? sequenceKind;

  final VoidCallback forward;
  final VoidCallback reset;
  final VoidCallback skipSequence;
  final Function(bool) setTutorialTransitioning;

  final int completedSteps;
  final int totalSteps;

  const TutorialOverlayWidget({
    required this.model,
    required this.sequenceKind,
    required this.forward,
    required this.reset,
    required this.skipSequence,
    required this.setTutorialTransitioning,
    required this.completedSteps,
    required this.totalSteps,
    super.key,
  });

  /// Whether this card carries the sequence-wide Skip control.
  ///
  /// Nearly every card does, so the way out sits in the same corner
  /// throughout a walkthrough. Four cards do not: an uncatalogued sequence (a
  /// test's) has nothing to skip out of, a branch's decline choice IS the
  /// skip, a step may opt out ([TutorialStepStyle.showsSkip] — the greeting),
  /// and a **one-step run** offers the learner nothing by it: skipping there
  /// is indistinguishable from finishing, which a tap anywhere already does.
  static bool showsSkip({
    required TutorialSequenceKind? sequenceKind,
    required TutorialStepStyle style,
    required int totalSteps,
  }) =>
      sequenceKind != null &&
      totalSteps > 1 &&
      !style.isBranch &&
      style.showsSkip;

  /// Whether this card carries a Next button: every card with no tap that
  /// moves on (#10106). A card that lights something to tap
  /// ([TutorialStepTemplate.lightsTapTarget]) and an armed step, whose tap is
  /// the learner's own choice, leave that as the way forward, and a branch's
  /// choices are its own. The greeting has Next even when its word can be
  /// tapped: that only collects the word and opens its card.
  static bool showsNext({
    required TutorialStepData data,
    required TutorialStepStyle style,
  }) => !style.isBranch && !data.isArmed && !style.lightsTapTarget;

  @override
  State<TutorialOverlayWidget> createState() => _TutorialOverlayWidgetState();
}

class _TutorialOverlayWidgetState extends State<TutorialOverlayWidget> {
  bool _visible = false;

  /// Where the current step's spotlights are on screen. Re-read every frame; a
  /// target whose widget has no attached render box simply contributes no hole.
  List<Rect> _spotlightRects = const [];

  /// Runs for [TutorialConstants.minimumCardTime] from the frame the current
  /// card comes on screen ([_monitorTargetWidget]); discarded when the card
  /// goes or another replaces it ([_discardCardTimer]).
  Timer? _cardTimer;

  @override
  void initState() {
    super.initState();

    if (widget.model.activeTutorial == null) {
      ErrorHandler.logError(
        e: "TutorialOverlayWidget launched with no active tutorial",
        data: widget.model.toJson(),
      );
      widget.reset();
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => _setVisible(true));
    _scheduleMonitor();
  }

  @override
  void didUpdateWidget(TutorialOverlayWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.model;
    final now = widget.model;
    if (old.stepIndex != now.stepIndex ||
        old.activeTutorial?.tutorialType != now.activeTutorial?.tutorialType) {
      // The monitor measures post-frame, so the incoming step's first frame
      // would otherwise render against the OUTGOING step's rects — the card
      // and scrim hole flash at the previous target, then jump. Cleared, the
      // step shows nothing until it has been measured, and appears once, in
      // place.
      _spotlightRects = const [];
      // A new card gets its own first moment, even when the card never left
      // the screen (an armed step completed from its spotlight).
      _discardCardTimer();
    }
  }

  @override
  void dispose() {
    _discardCardTimer();
    super.dispose();
  }

  /// Registers the next monitor pass AND asks for the frame that runs it.
  /// addPostFrameCallback alone does not schedule a frame, so on an idle
  /// screen the loop — and the "target vanished → tear down" check with it —
  /// simply stopped. Cost: a continuous frame while the overlay is up;
  /// accepted, the overlay is short-lived by design.
  void _scheduleMonitor() {
    WidgetsBinding.instance.addPostFrameCallback(_monitorTargetWidget);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  TutorialStepData? get _stepData {
    final tutorial = widget.model.activeTutorial;
    if (tutorial == null) return null;
    return tutorial.dataAt(widget.model.stepIndex);
  }

  /// Polls each frame while the overlay is active, repositioning the spotlight
  /// as its targets move, deciding when the overlay has nothing left to point
  /// at, and starting the card's first moment once it is on screen.
  void _monitorTargetWidget(Duration _) {
    if (!mounted) return;

    final data = _stepData;
    if (data == null) {
      _scheduleMonitor();
      return;
    }

    final rects = <Rect>[];
    for (final key in data.targetKeys) {
      final box = _currentRenderBox(key);
      if (box == null) continue;
      rects.add(TutorialTarget.visibleRect(box));
    }
    final hostRects = data.spotlightRects?.call();
    if (hostRects != null) rects.addAll(hostRects);

    // A step with no spotlight to lose says for itself when it stops applying.
    if (data.surfaceIsVisible?.call() == false &&
        !widget.model.isStepTransitioning &&
        _visible) {
      widget.reset();
      return;
    }

    // A step with no targets is about the app rather than anything on screen,
    // so there is nothing that can vanish out from under it.
    if (data.hasSpotlight && rects.isEmpty) {
      // Every target is gone. A multi-target step survives losing some of them
      // — only losing all of them means there is nothing left to light.
      final notTransitioning = !widget.model.isStepTransitioning;
      if (notTransitioning && _visible) {
        // Armed steps included: the learner has navigated away to do the thing
        // the step asked for, so the overlay gets out of the way. The
        // controller keeps watching, and the tutorial resumes when they've
        // done it.
        widget.reset();
        return;
      }
    }

    if (!_sameRects(rects, _spotlightRects)) {
      setState(() => _spotlightRects = rects);
    }

    // Nothing to do when it ends: [_acceptsInput] asks whether it still runs.
    if (_cardTimer == null && _showsCard) {
      _cardTimer = Timer(TutorialConstants.minimumCardTime, () {});
    }

    _scheduleMonitor();
  }

  bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Duration get _duration => FluffyThemes.animationDuration;

  RenderBox? _currentRenderBox(String stepKey) {
    try {
      final target = MatrixState.pAnyState.layerLinkAndKey(stepKey);
      final renderBox =
          target.key.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.attached || !renderBox.hasSize) {
        return null;
      }
      return renderBox;
    } catch (e) {
      ErrorHandler.logError(
        e: "Error finding render box for tutorial step with key $stepKey: $e",
        data: {},
      );
      return null;
    }
  }

  /// The box containing everything the step lit — the target itself for a single
  /// one, the group's bounds for several.
  Rect? get _anchorRect {
    if (_spotlightRects.isEmpty) return null;
    return _spotlightRects.reduce((a, b) => a.expandToInclude(b));
  }

  Rect _inflated(Rect rect, double? padding) =>
      padding == null ? rect : rect.inflate(padding);

  /// Whether the card is on screen: not mid-transition and, on a step that
  /// lights something, measured, so it never flies in from the corner.
  bool get _showsCard {
    final data = _stepData;
    if (data == null) return false;
    return _visible && (!data.hasSpotlight || _spotlightRects.isNotEmpty);
  }

  /// Whether the card answers the learner: up, not mid-transition, and past
  /// its first moment on screen, so a tap meant for the card before cannot
  /// move past this one unseen.
  bool get _acceptsInput {
    final cardTimer = _cardTimer;
    return _visible &&
        !widget.model.isStepTransitioning &&
        cardTimer != null &&
        !cardTimer.isActive;
  }

  void _discardCardTimer() {
    _cardTimer?.cancel();
    _cardTimer = null;
  }

  void _setVisible(bool visible) {
    if (_visible == visible) return;
    if (!visible) _discardCardTimer();
    if (mounted) {
      setState(() => _visible = visible);
    }
  }

  Future<void> _next(TutorialStep step) async {
    final success = await _executeStepCallback(step);
    if (success) widget.forward();
  }

  Future<bool> _executeStepCallback(TutorialStep step) async {
    if (!_acceptsInput) return false;
    try {
      _setVisible(false);
      widget.setTutorialTransitioning(true);

      final onTap = step.data.onTap;
      final canShowNextStep = step.data.canShowNextStep;
      if (onTap != null) {
        await Future.wait([onTap.call(), Future.delayed(_duration)]);
      } else {
        await Future.delayed(_duration);
      }

      if (!canShowNextStep()) return false;
    } catch (e, s) {
      ErrorHandler.logError(
        e: "Error executing tutorial step callback",
        s: s,
        data: {"stepType": step.type.name, "stepIndex": step.index},
      );
      return false;
    } finally {
      widget.setTutorialTransitioning(false);
      _setVisible(true);
    }

    return true;
  }

  /// Completes the armed step: the learner's pointer landed inside the
  /// spotlight, and ALSO falls through to do the thing the step asked for. So
  /// it counts even in the card's first moment, when a dismissal does not. The
  /// arming still completes the step when the learner acts with the card NOT
  /// up (torn down by its surface unmounting).
  void _onSpotlightPointerDown() {
    if (!_visible) return;
    widget.forward();
  }

  /// Dismisses the armed step: a tap anywhere but the spotlight, or activating
  /// the message. The step is done and marked seen — shown is seen — because
  /// leave-it-armed dismissal re-offered the card on every return visit, which
  /// read as the tutorial repeating itself.
  void _dismissArmedStep() {
    if (!_acceptsInput) return;
    widget.forward();
  }

  /// The card's Skip and a branch's declining choice. Waits out the card's
  /// first moment like every other control on it: a stray tap landing here
  /// ends the whole walkthrough, not just the card.
  void _skipSequence() {
    if (!_acceptsInput) return;
    widget.skipSequence();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final tutorial = model.activeTutorial;
    final stepIndex = model.stepIndex;
    final l10n = L10n.of(context);
    final step = tutorial?.step(stepIndex, l10n);
    final data = _stepData;

    if (step == null || data == null) return const SizedBox.shrink();

    final showsCard = _showsCard;

    // The holes, inflated once and shared between the scrim's cut-outs and the
    // armed step's pointer barrier so what looks lit and what is reachable
    // cannot drift apart.
    final spotlights = [
      for (final rect in _spotlightRects) _inflated(rect, step.style.padding),
    ];

    final scrim = _TutorialScrim(
      visible: showsCard,
      duration: _duration,
      spotlightRects: spotlights,
      borderRadius: step.style.borderRadius ?? 16,
    );

    final showsSkip = TutorialOverlayWidget.showsSkip(
      sequenceKind: widget.sequenceKind,
      style: step.style,
      totalSteps: widget.totalSteps,
    );

    final wordBubble = data.wordBubble?.call();
    final showsNext = TutorialOverlayWidget.showsNext(
      data: data,
      style: step.style,
    );

    // What a tap anywhere does — on the scrim and on the card alike. An armed
    // step completes on it (a tap inside the spotlight ALSO falls through to
    // the lit target, see the barrier below). A branch step is asking a
    // question, so a tap anywhere but its buttons does nothing — otherwise a
    // tap aimed at a button that just misses would advance past the question.
    // Everything else advances. Not gated on the card being visible: the
    // handlers refuse a hidden or just-shown card themselves, and gating here
    // flipped the message's button role off and on at every step, which a
    // screen reader hears as the control changing under it.
    final VoidCallback? onTapAnywhere = data.isArmed
        ? _dismissArmedStep
        : step.style.isBranch
        ? null
        : () => _next(step);

    final card = _TutorialStepCard(
      // Keyed so the card keeps its element — and the focus it holds — while
      // the barrier beside it in the stack comes and goes.
      key: const ValueKey('tutorial-step-card'),
      step: step,
      anchor: _anchorRect,
      showsSkip: showsSkip,
      showsNext: showsNext,
      completedSteps: widget.completedSteps,
      totalSteps: widget.totalSteps,
      wordBubble: wordBubble,
      visible: showsCard,
      onAdvance: () => _next(step),
      onSkipSequence: _skipSequence,
      onCardTap: onTapAnywhere,
      activateHint: data.isArmed ? l10n.dismiss : l10n.continueText,
    );

    // Modal to the keyboard and to assistive tech, but never to the learner's
    // pointer on an armed step. The scope keeps Tab inside the card and maps
    // Escape to the card's way out — Skip where it shows one, the declining
    // choice on a branch, nothing on a card without one. A tap step hides the
    // app under it from assistive tech; an armed step does not — telling
    // someone to tap a role while hiding that role from their screen reader
    // is the trap this avoids. See tutorials.instructions.md § Accessibility.
    // Escape skips at once, even in the card's first moment: it only ends
    // the walkthrough, and the modal hands focus back before calling it, so
    // refusing it would strand focus behind a card still up.
    return OverlayKeyboardModal(
      onDismiss: showsSkip || step.style.isBranch ? widget.skipSequence : null,
      staysInFront: true,
      child: BlockSemantics(
        blocking: !data.isArmed,
        child: Stack(
          children: [
            if (step.style.dimsBackground) IgnorePointer(child: scrim),
            // The pointer layer. Neither surface has a semantics node: the
            // screen reader's tap-anywhere is the card's message
            // ([TutorialTooltipWidget.onActivate]), so assistive tech never
            // lands on an unlabeled tap surface here.
            if (!data.isArmed)
              Positioned.fill(
                child: MouseRegion(
                  cursor: onTapAnywhere != null
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.basic,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: onTapAnywhere,
                    child: const SizedBox.expand(),
                  ),
                ),
              )
            // An armed step hands back the lit target — and only the lit
            // target. The learner has to reach the thing the step is pointing
            // at themselves, so a pointer inside the spotlight falls through
            // to the app (and completes the step on the way — see
            // [_onSpotlightPointerDown]). Everywhere else the overlay behaves
            // like an overlay: nothing under the scrim can be hovered or
            // clicked, and a tap dismisses.
            else if (showsCard)
              Positioned.fill(
                child: _SpotlightPassthrough(
                  holes: spotlights,
                  onHolePointerDown: _onSpotlightPointerDown,
                  // The dismiss surface. No MouseRegion: the scrim reads as
                  // inert background (default arrow), dismissal is an escape
                  // hatch rather than a call to action.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _dismissArmedStep,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            card,
          ],
        ),
      ),
    );
  }
}

/// The darkened layer with one cut-out per lit target. [spotlightRects] are
/// the final, already-inflated holes, shared with the armed step's pointer
/// barrier.
class _TutorialScrim extends StatelessWidget {
  const _TutorialScrim({
    required this.visible,
    required this.duration,
    required this.spotlightRects,
    required this.borderRadius,
  });

  final bool visible;
  final Duration duration;
  final List<Rect> spotlightRects;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: visible ? 1.0 : 0.0,
      duration: duration,
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.infinite,
          painter: _ScrimPainter(
            color: Colors.black.withValues(
              alpha: Theme.of(context).scrimOpacity,
            ),
            holes: [
              for (final rect in spotlightRects)
                RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paints the scrim and clears one hole per lit target. Not a
/// `ColorFiltered(srcOut)` over white holes: on web, once the scene holds a
/// platform view (the goal header's embed shield is one), CanvasKit applied
/// that filter to transparent pixels too and painted the app black.
class _ScrimPainter extends CustomPainter {
  _ScrimPainter({required this.color, required this.holes});

  final Color color;
  final List<RRect> holes;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());
    canvas.drawRect(bounds, Paint()..color = color);
    final clear = Paint()..blendMode = BlendMode.clear;
    for (final hole in holes) {
      canvas.drawRRect(hole, clear);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScrimPainter old) =>
      old.color != color || !listEquals(old.holes, holes);
}

/// The armed step's pointer barrier. Claims every pointer except those inside
/// a spotlight [holes] rect: those fall through to the lit target underneath,
/// observed on the way ([onHolePointerDown]) so the step completes on the
/// learner's first touch without ever stealing the touch itself. Only TAPS
/// fall through — scroll signals are claimed even inside a hole, because a
/// wheel over the lit target scrolled the surface under a held overlay, and
/// the learner could strand the target half off screen with no way back.
/// [child] is the dismiss surface for everything else — and because the
/// barrier claims those hits, hovers stop here too: nothing under the scrim
/// shows the cursor it would show if it were reachable.
class _SpotlightPassthrough extends SingleChildRenderObjectWidget {
  const _SpotlightPassthrough({
    required this.holes,
    required this.onHolePointerDown,
    required super.child,
  });

  /// Where pointers pass through, in global coordinates — the spotlight rects
  /// are measured global-side ([_TutorialOverlayWidgetState._spotlightRects]),
  /// and [_RenderSpotlightPassthrough] converts each hit back to global before
  /// comparing.
  final List<Rect> holes;

  final VoidCallback onHolePointerDown;

  @override
  _RenderSpotlightPassthrough createRenderObject(BuildContext context) =>
      _RenderSpotlightPassthrough(holes, onHolePointerDown);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSpotlightPassthrough renderObject,
  ) {
    renderObject
      ..holes = holes
      ..onHolePointerDown = onHolePointerDown;
  }
}

class _RenderSpotlightPassthrough extends RenderProxyBox {
  _RenderSpotlightPassthrough(this.holes, this.onHolePointerDown);

  /// Hit-test-only state: nothing is painted, so updates need no repaint.
  List<Rect> holes;
  VoidCallback onHolePointerDown;

  bool _inHole(Offset localPosition) {
    final globalPosition = localToGlobal(localPosition);
    return holes.any((hole) => hole.contains(globalPosition));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (_inHole(position)) {
      // Inside a hole: join the hit path (so [handleEvent] sees the pointer
      // going by) WITHOUT claiming it, so hit testing continues to the app
      // underneath — the same contract as [HitTestBehavior.translucent].
      result.add(BoxHitTestEntry(this, position));
      return false;
    }
    // Outside every hole: the child (the dismiss surface) claims the hit,
    // which is what blocks clicks and hovers from reaching under the scrim.
    return super.hitTest(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    // Checked again: a hit on the dismiss surface puts this box on the path
    // too, and that pointer is a dismissal, not the learner's touch.
    if (event is PointerDownEvent && _inHole(entry.localPosition)) {
      onHolePointerDown();
    }
    if (event is PointerScrollEvent) {
      // This entry precedes the app's in the hit path (the overlay is hit
      // first), so registering first wins the resolver and the scrollable
      // under the hole never scrolls. The no-op is the point: the signal is
      // claimed so nothing moves.
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
    }
  }
}

enum _TooltipPlacement {
  /// Just above or just below what was lit.
  anchored,

  /// The middle of the screen — a step with nothing lit, about the app.
  centered,

  /// The bottom of the screen — a step with nothing lit, about the screen.
  screenBottom,

  /// The bottom of what was lit, centred on it. For a target too big to sit
  /// beside: the card belongs to that surface, so it sits ON it rather than
  /// drifting to the middle of a screen the surface may occupy only half of.
  anchorBottom,
}

/// Places the tooltip per [_TutorialStepCard._placement].
class _TutorialTooltipPlacement extends StatelessWidget {
  final _TooltipPlacement placement;
  final Rect? anchor;
  final bool showAbove;
  final double? left;
  final double padding;

  /// The card's measured size, needed to seat it INSIDE the anchor's bottom
  /// edge rather than hanging past it.
  final Size tooltipSize;
  final Widget child;

  const _TutorialTooltipPlacement({
    required this.placement,
    required this.anchor,
    required this.showAbove,
    required this.left,
    required this.padding,
    required this.tooltipSize,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final size = tooltipSize;
    final anchor = this.anchor;
    // Always a Positioned: the card is one element for the whole run (it
    // holds keyboard and screen-reader focus), so a change of placement has
    // to move it, never rebuild it.
    if (anchor == null ||
        placement == _TooltipPlacement.centered ||
        placement == _TooltipPlacement.screenBottom) {
      return Positioned(
        left: (screen.width - size.width) / 2,
        top: placement == _TooltipPlacement.screenBottom
            ? screen.height - size.height - padding * 2
            : (screen.height - size.height) / 2,
        child: child,
      );
    }

    if (placement == _TooltipPlacement.anchorBottom) {
      // Clamped, so a target running past the bottom of the screen (or taller
      // than it) still leaves the whole card visible.
      // Its top limit is the safe area's, for the reason [_showAbove] gives.
      final highest = MediaQuery.paddingOf(context).top + padding;
      final top = (anchor.bottom - size.height - padding * 2).clamp(
        highest,
        (screen.height - size.height - padding).clamp(highest, screen.height),
      );
      return Positioned(left: left, top: top, child: child);
    }

    return Positioned(
      left: left,
      top: showAbove
          ? anchor.top - padding - size.height
          : anchor.bottom + padding,
      child: child,
    );
  }
}

/// One step's card, seated relative to what was lit — the placement math
/// lives here, beside the card it positions.
class _TutorialStepCard extends StatelessWidget {
  const _TutorialStepCard({
    required this.step,
    required this.anchor,
    required this.showsSkip,
    required this.showsNext,
    required this.completedSteps,
    required this.totalSteps,
    required this.wordBubble,
    required this.visible,
    required this.onAdvance,
    required this.onSkipSequence,
    required this.onCardTap,
    required this.activateHint,
    super.key,
  });

  final TutorialStep step;

  /// The box containing everything the step lit; null when nothing is.
  final Rect? anchor;

  /// See [TutorialOverlayWidget.showsSkip].
  final bool showsSkip;

  /// See [TutorialOverlayWidget.showsNext].
  final bool showsNext;

  final int completedSteps;
  final int totalSteps;

  /// See [TutorialStepData.wordBubble].
  final TutorialGreeting? wordBubble;

  /// False while the step is being measured or is mid-transition. The card is
  /// still built — hidden and inert — so it keeps its element and the focus
  /// it holds; unmounting it dropped keyboard and screen-reader focus on the
  /// floor at every step (#9050).
  final bool visible;

  /// Advances past this step — Next, or a branch's advance choice.
  final VoidCallback onAdvance;

  final VoidCallback onSkipSequence;

  /// What a tap on the card does — the overlay's tap-anywhere, so a tap on
  /// the card body does what a tap on the scrim does instead of falling
  /// through the card onto the pointer layer beneath. Null on a branch step.
  /// Also what activating the message with a keyboard or a screen reader
  /// does ([TutorialTooltipWidget.onActivate]).
  final VoidCallback? onCardTap;

  /// See [TutorialTooltipWidget.activateHint].
  final String activateHint;

  static const double _tooltipPadding = 8.0;

  /// The card's outer box, as [TutorialTooltipContainerWidget] draws it: the
  /// padding on both sides of its width, and once on its height.
  Size get _paddedSize => Size(
    step.style.tooltipSize.width + _tooltipPadding * 2,
    _cardHeight + _tooltipPadding,
  );

  /// The step's height, less the progress row on a run that has none.
  double get _cardHeight =>
      step.style.tooltipSize.height -
      (TutorialTooltipWidget.showsProgress(totalSteps)
          ? 0.0
          : TutorialTooltipWidget.progressRowHeight);

  /// The vertical room one placement needs: the card plus the breathing space
  /// on both sides of it.
  double get _gap => _paddedSize.height + _tooltipPadding * 2;

  /// The single answer to "does the card fit above what was lit?" —
  /// [_placement] decides *whether* to anchor from it, and
  /// [_TutorialTooltipPlacement] then puts the card on that side.
  ///
  /// Above stops at the top safe-area inset: a card over a phone's status bar,
  /// or over the bar a phone's browser lays across the top of the page
  /// ([OpenInAppBarInset]), cannot be read.
  bool _showAbove(BuildContext context, Rect anchor) =>
      anchor.top - _gap >= MediaQuery.paddingOf(context).top;

  /// Where the tooltip goes, decided by whether there is room beside what was
  /// lit rather than by how many things were lit.
  ///
  /// Two stacked buttons have tight bounds and read best anchored just above
  /// them. Map pins scattered across the map have bounds spanning the viewport,
  /// leaving no room either side — that takes the bottom, so the card never
  /// covers what it just lit. A target as big as the map has the same problem,
  /// and anchoring it pushed the card clean off the top edge, which read as the
  /// step silently doing nothing. A step with nothing lit has no "beside" at
  /// all, so it centers.
  _TooltipPlacement _placement(BuildContext context) {
    final anchor = this.anchor;
    // A step with no scrim is about the whole screen, so its card takes the
    // bottom rather than sitting in the middle of what it is describing.
    if (anchor == null) {
      return step.style.dimsBackground
          ? _TooltipPlacement.centered
          : _TooltipPlacement.screenBottom;
    }

    final fitsBelow = anchor.bottom + _gap <= MediaQuery.sizeOf(context).height;
    if (_showAbove(context, anchor) || fitsBelow) {
      return _TooltipPlacement.anchored;
    }
    // Too big to sit beside — a panel, or the map. The card takes the bottom of
    // the TARGET, centred on it, not the bottom of the screen: a course panel
    // occupies one column, and a card centred on the screen there reads as
    // belonging to the map beside it.
    return _TooltipPlacement.anchorBottom;
  }

  /// Left edge for a tooltip centered on [anchor], nudged back inside the
  /// screen when centering would push it off either side. A screen too narrow
  /// to pad the card on both sides centres it instead — a 300-wide card on a
  /// 320-wide phone (#9621) — and one narrower than the card keeps the card's
  /// left edge on it.
  double _left(BuildContext context, Rect anchor) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final tip = _paddedSize;
    if (tip.width + _tooltipPadding * 2 >= screenWidth) {
      return math.max(0.0, (screenWidth - tip.width) / 2);
    }
    final centered = anchor.center.dx - tip.width / 2;
    return centered.clamp(
      _tooltipPadding,
      screenWidth - tip.width - _tooltipPadding,
    );
  }

  @override
  Widget build(BuildContext context) {
    final anchor = this.anchor;
    final style = step.style;
    final onCardTap = this.onCardTap;
    final placement = _placement(context);
    final showAbove = anchor != null && _showAbove(context, anchor);
    final card = TutorialTooltipContainerWidget(
      width: style.tooltipSize.width,
      height: _cardHeight,
      // A card shorter than its room stays against what it describes: under
      // a target it sits below, in the middle when centred, otherwise at the
      // bottom, which is the target's side or the screen's edge.
      alignment: switch (placement) {
        _TooltipPlacement.centered => Alignment.center,
        _TooltipPlacement.anchored when !showAbove => Alignment.topCenter,
        _ => Alignment.bottomCenter,
      },
      padding: _tooltipPadding,
      // On an armed card it is a real click target like everywhere else: the
      // card sits above the armed step's pointer barrier.
      onSkip: showsSkip ? onSkipSequence : null,
      onNext: showsNext ? onAdvance : null,
      currentStep: completedSteps,
      totalSteps: totalSteps,
      text: style.tooltip,
      choices: style.choices,
      wordBubble: wordBubble,
      onChoice: (outcome) => switch (outcome) {
        TutorialChoiceOutcome.advance => onAdvance(),
        TutorialChoiceOutcome.decline => onSkipSequence(),
      },
      onActivate: onCardTap,
      activateHint: activateHint,
    );

    return _TutorialTooltipPlacement(
      placement: placement,
      anchor: anchor,
      showAbove: showAbove,
      left: anchor == null ? null : _left(context, anchor),
      padding: _tooltipPadding,
      tooltipSize: _paddedSize,
      // Hidden, not gone: see [visible]. Ignoring pointers also strips the
      // hidden card's semantic actions, so nothing can be activated unseen;
      // its node stays, so focus does.
      child: IgnorePointer(
        ignoring: !visible,
        child: Opacity(
          opacity: visible ? 1.0 : 0.0,
          alwaysIncludeSemantics: true,
          child: MouseRegion(
            cursor: onCardTap != null
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            // Pointer only: the card's accessible tap is the message's.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: onCardTap,
              child: card,
            ),
          ),
        ),
      ),
    );
  }
}
