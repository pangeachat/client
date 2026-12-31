import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

/// Makes an overlay entry modal to the keyboard (#9191). An [OverlayEntry] is
/// no route, so it gets none of what [ModalRoute] gives a dialog: its controls
/// land in the focus scope above the [Overlay], where Tab from the page never
/// reaches them, and Tab keeps walking the page behind the scrim. This gives
/// the entry a scope of its own, so Tab cycles through its controls; maps
/// Escape ([DismissIntent]) to [onDismiss]; and on close hands focus back to
/// the node that held it when the entry opened.
///
/// A dialog route wraps its content in this too when its barrier cannot
/// dismiss it, which turns off the route's own Escape, or when it opens by
/// itself over a page that may claim focus ([holdsFocusInRoute]): the
/// get-the-app dialog (#10332).
class OverlayKeyboardModal extends StatefulWidget {
  /// What Escape does. Null means nothing: the key is still consumed here, so
  /// it never reaches whatever the page behind the overlay would do with it.
  /// A tutorial card with no way out (the greeting, a one-step run) passes
  /// null rather than skipping a sequence the learner has not been offered
  /// a way out of.
  final VoidCallback? onDismiss;

  /// Whether this modal is drawn over any that opens after it, and so keeps the
  /// keyboard: the tutorial card, over the message toolbar its steps open.
  final bool staysInFront;

  /// For a modal inside a dialog route: whether it takes the keyboard back
  /// when something that is not inside it claims focus while its route is the
  /// current one. A route does not stop the page behind it from requesting
  /// focus, and a dialog that opens by itself opens over a page that is still
  /// loading and may do so: Tab then walks that page and Escape goes to it
  /// (#10332). A route pushed over the dialog, or a modal opened in front of
  /// it, keeps what it claims. Off for an overlay entry, whose controls move
  /// focus to the page on purpose: editing a message focuses the composer.
  final bool holdsFocusInRoute;
  final Widget child;

  const OverlayKeyboardModal({
    required this.onDismiss,
    required this.child,
    this.staysInFront = false,
    this.holdsFocusInRoute = false,
    super.key,
  });

  @override
  State<OverlayKeyboardModal> createState() => _OverlayKeyboardModalState();
}

class _OverlayKeyboardModalState extends State<OverlayKeyboardModal>
    with WidgetsBindingObserver {
  /// The open modals, the one in front last.
  static final List<_OverlayKeyboardModalState> _open = [];

  final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: 'OverlayKeyboardModal',
  );
  FocusNode? _focusBeforeOpen;

  /// Whether focus was here when the app last lost it.
  bool _hadFocus = false;

  /// The route this modal is in, for [OverlayKeyboardModal.holdsFocusInRoute].
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final goesBehind = _open.lastOrNull?.widget.staysInFront ?? false;
    _open.insert(goesBehind ? _open.length - 1 : _open.length, this);
    _focusBeforeOpen = FocusManager.instance.primaryFocus;
    // Not `autofocus`: it is a no-op while the enclosing scope already has a
    // focused child, and it always has one when a focused control opened the
    // overlay. Focus lands on the scope, not a control, so no ring shows
    // until the learner presses Tab.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _open.last == this) _scopeNode.requestFocus();
    });
    if (widget.holdsFocusInRoute) {
      FocusManager.instance.addListener(_holdFocusInRoute);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.holdsFocusInRoute) _route = ModalRoute.of(context);
  }

  void _holdFocusInRoute() {
    if (!mounted || _open.last != this) return;
    // Closing, or under a route pushed over this one.
    if (!(_route?.isCurrent ?? false)) return;
    final manager = FocusManager.instance;
    final focus = manager.primaryFocus;
    // The root scope holds focus while the app has none: [didChangeViewFocus]
    // takes it back from there.
    if (focus == null || focus == manager.rootScope) return;
    if (focus == _scopeNode || focus.ancestors.contains(_scopeNode)) return;
    _scopeNode.requestFocus();
  }

  /// On web the app loses focus with its browser tab, and a modal can open
  /// while it has none. When the app regains focus, the framework gives it to
  /// the page behind the modal. So the modal takes it back if it has it, or had
  /// it and nothing else has claimed it since.
  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    switch (event.state) {
      case ViewFocusState.unfocused:
        _hadFocus = _scopeNode.hasFocus;
      case ViewFocusState.focused:
        final manager = FocusManager.instance;
        final unclaimed = manager.primaryFocus == manager.rootScope;
        if (_scopeNode.hasFocus || (_hadFocus && unclaimed)) {
          _scopeNode.requestFocus();
        }
    }
  }

  /// Hands focus to the modal behind this one or, with none, back to whatever
  /// held it when the overlay opened, unless something else claimed focus on
  /// the way out: editing a message closes the toolbar and focuses the
  /// composer, and that claim stands.
  void _handFocusBack() {
    final behind = _open.lastWhereOrNull((modal) => modal != this);
    final next = behind?._scopeNode ?? _focusBeforeOpen;
    // Not a toolbar that has closed since: its scope would take the keyboard
    // and leave it nowhere.
    final isOnScreen = next?.context?.mounted ?? false;
    if (_scopeNode.hasFocus && isOnScreen) next!.requestFocus();
  }

  /// Escape hands focus back before the entry goes rather than after, so the
  /// move reaches the browser in the same semantics update that removes the
  /// overlay. A frame later, the web engine has already parked focus on the
  /// page's first control, and a screen reader follows it there.
  void _dismiss() {
    final onDismiss = widget.onDismiss;
    if (onDismiss == null) return;
    _handFocusBack();
    onDismiss();
  }

  @override
  void deactivate() {
    // Every other way of closing. Children detach before dispose() runs, so
    // this is the last point where the scope still knows it holds focus.
    _handFocusBack();
    super.deactivate();
  }

  @override
  void dispose() {
    _open.remove(this);
    FocusManager.instance.removeListener(_holdFocusInRoute);
    WidgetsBinding.instance.removeObserver(this);
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => _dismiss(),
        ),
        // Tab and Shift+Tab are always consumed here. The default focus
        // actions report the key unhandled when there is nowhere to move —
        // a card with one control — and on web an unhandled Tab falls
        // through to the browser, whose native Tab parks focus on the host
        // element outside the scope (#9050).
        NextFocusIntent: CallbackAction<NextFocusIntent>(
          onInvoke: (_) => FocusManager.instance.primaryFocus?.nextFocus(),
        ),
        PreviousFocusIntent: CallbackAction<PreviousFocusIntent>(
          onInvoke: (_) => FocusManager.instance.primaryFocus?.previousFocus(),
        ),
      },
      child: FocusScope(node: _scopeNode, child: widget.child),
    );
  }
}
