import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

/// Keeps keyboard focus with the exercises. An answered exercise's choices
/// can no longer hold focus, which would then fall back to whatever had it
/// before, such as the header's End practice. Focus waits here instead, where
/// Enter does nothing. It goes back to a button that was only busy, or moves
/// to the next exercise's first choice or microphone, or to the Continue an
/// answered exercise shows. A closed hint's focus moves there too, since the
/// hint may sit after the choices. Focus outside the exercises is left alone, so a
/// learner using a mouse sees no change.
///
/// Inside a [PracticePanelFocus] it also takes the focus of what it replaces:
/// the start page's Start.
class PracticeExerciseFocus extends StatefulWidget {
  /// The exercise on screen, or null while one loads.
  final Object? exercise;
  final bool isComplete;
  final Widget child;

  const PracticeExerciseFocus({
    required this.exercise,
    required this.isComplete,
    required this.child,
    super.key,
  });

  @override
  State<PracticeExerciseFocus> createState() => _PracticeExerciseFocusState();
}

class _PracticeExerciseFocusState extends State<PracticeExerciseFocus> {
  final FocusNode _all = FocusNode(
    debugLabel: 'practice exercise',
    skipTraversal: true,
  );
  final FocusNode _choices = FocusNode(
    debugLabel: 'practice choices',
    skipTraversal: true,
    canRequestFocus: false,
  );
  final FocusNode _continue = FocusNode(
    debugLabel: 'practice continue',
    skipTraversal: true,
    canRequestFocus: false,
  );

  final FocusNode _tip = FocusNode(
    debugLabel: 'practice tip',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// What has focus among the exercises, and what lost it by being disabled,
  /// such as the microphone while a recording starts.
  FocusNode? _focused;
  FocusNode? _busy;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusMoved);
    // The page this replaces still has its focus here: it leaves the tree
    // after this one is built.
    if (!PracticePanelFocus._hasFocus(context)) return;
    _all.requestFocus();
    _focusExercise();
  }

  void _onFocusMoved() {
    final previous = _focused;
    _focused = null;
    // Focus that a disabled button gave up may have landed on another control
    // of the exercise, outside it, or here, where it last waited.
    if (previous?.context != null && !previous!.canRequestFocus) {
      if (previous.ancestors.contains(_tip)) {
        _setBusy(null);
        _all.requestFocus();
        _focusExercise();
        return;
      }
      _setBusy(previous);
      if (!_all.hasPrimaryFocus) _all.requestFocus();
      return;
    }
    if (_all.hasPrimaryFocus) return;
    _setBusy(null);
    if (_all.hasFocus) _focused = FocusManager.instance.primaryFocus;
  }

  void _setBusy(FocusNode? node) {
    _busy?.removeListener(_onBusyChanged);
    _busy = node?..addListener(_onBusyChanged);
  }

  void _onBusyChanged() {
    final busy = _busy;
    if (busy == null || !busy.canRequestFocus) return;
    _setBusy(null);
    if (_all.hasPrimaryFocus) busy.requestFocus();
  }

  @override
  void didUpdateWidget(PracticeExerciseFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = !identical(oldWidget.exercise, widget.exercise);
    final completed = !oldWidget.isComplete && widget.isComplete;
    if (!(changed || completed) || !_all.hasFocus) return;
    _focused = null;
    _setBusy(null);
    _all.requestFocus();
    _focusExercise();
  }

  /// Moves focus on to the exercise's first choice, or its Continue.
  void _focusExercise() {
    if (widget.exercise == null) return;
    final target = widget.isComplete ? _continue : _choices;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) target.traversalDescendants.firstOrNull?.requestFocus();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusMoved);
    _setBusy(null);
    _all.dispose();
    _choices.dispose();
    _continue.dispose();
    _tip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PracticeFocusNodes(
    choices: _choices,
    continueButton: _continue,
    tip: _tip,
    child: Focus(focusNode: _all, includeSemantics: false, child: widget.child),
  );
}

/// The part of the practice panel its pages replace each other in, so
/// [PracticeExerciseFocus] can tell that the page it replaces had focus.
class PracticePanelFocus extends StatefulWidget {
  final Widget child;

  const PracticePanelFocus({required this.child, super.key});

  static bool _hasFocus(BuildContext context) =>
      context
          .findAncestorStateOfType<_PracticePanelFocusState>()
          ?._node
          .hasFocus ??
      false;

  @override
  State<PracticePanelFocus> createState() => _PracticePanelFocusState();
}

class _PracticePanelFocusState extends State<PracticePanelFocus> {
  final FocusNode _node = FocusNode(
    debugLabel: 'practice panel',
    skipTraversal: true,
    canRequestFocus: false,
  );

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, includeSemantics: false, child: widget.child);
}

class _PracticeFocusNodes extends InheritedWidget {
  final FocusNode choices;
  final FocusNode continueButton;
  final FocusNode tip;

  const _PracticeFocusNodes({
    required this.choices,
    required this.continueButton,
    required this.tip,
    required super.child,
  });

  @override
  bool updateShouldNotify(_PracticeFocusNodes oldWidget) => false;
}

/// Marks an exercise's choices (the microphone, for one spoken), its Continue
/// or its closable hint, for [PracticeExerciseFocus]; only [child] outside
/// one.
class PracticeFocusTarget extends StatelessWidget {
  final FocusNode Function(_PracticeFocusNodes nodes) _node;
  final Widget child;

  const PracticeFocusTarget.choices({required this.child, super.key})
    : _node = _choicesOf;

  const PracticeFocusTarget.continueButton({required this.child, super.key})
    : _node = _continueOf;

  const PracticeFocusTarget.tip({required this.child, super.key})
    : _node = _tipOf;

  static FocusNode _choicesOf(_PracticeFocusNodes nodes) => nodes.choices;
  static FocusNode _continueOf(_PracticeFocusNodes nodes) =>
      nodes.continueButton;
  static FocusNode _tipOf(_PracticeFocusNodes nodes) => nodes.tip;

  @override
  Widget build(BuildContext context) {
    final nodes = context
        .dependOnInheritedWidgetOfExactType<_PracticeFocusNodes>();
    if (nodes == null) return child;
    return Focus(
      focusNode: _node(nodes),
      includeSemantics: false,
      child: child,
    );
  }
}

/// Gives a practice button the ring it wears while it has the keyboard's
/// focus, set off from its edge: the button's own focus shade is too faint to
/// see. The button is rebuilt as the learner moves between keyboard and touch,
/// so the ring never stays on after a touch (accessibility.instructions.md,
/// Focus rings).
class PracticeFocusRing extends StatefulWidget {
  final Widget Function(BuildContext context, WidgetStateBorderSide ring)
  builder;

  const PracticeFocusRing({required this.builder, super.key});

  @override
  State<PracticeFocusRing> createState() => _PracticeFocusRingState();
}

class _PracticeFocusRingState extends State<PracticeFocusRing> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode _) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final side = FocusRingTapTarget.ringSide(
      context,
    ).copyWith(strokeAlign: 3.0);
    return widget.builder(
      context,
      WidgetStateBorderSide.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) &&
                FocusRingTapTarget.highlightsEnabled
            ? side
            : null,
      ),
    );
  }
}
