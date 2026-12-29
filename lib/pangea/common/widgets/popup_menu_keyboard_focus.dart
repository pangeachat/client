import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Makes a popup menu usable by keyboard: focus lands on its first item as
/// it opens, and the Up and Down arrows move between items.
///
/// Add one to the items of a [PopupMenuButton] or [showMenu]. It takes no
/// space and is not an item itself. A menu that can have no items takes it
/// through [forItems]: a [PopupMenuButton] opens nothing for an empty list,
/// and this entry alone would open an empty card.
///
/// The framework opens a popup menu with focus on the menu's route, not on an
/// item. On web, with the semantics tree on, the browser then has nothing in
/// the menu to focus: the button that opened it is blocked by the menu's
/// barrier, browser focus drops to the page body, and the framework parks
/// focus on the root scope when the view loses it. From there Escape and the
/// arrow keys reach nothing (#10333). With an item focused, the browser
/// focuses that item's element, and closing the menu returns focus to the
/// button the usual way.
///
/// The arrows are handled here because the framework's default shortcuts on
/// web give them to scrolling, not to focus, and a popup menu adds none of
/// its own.
class PopupMenuKeyboardFocus extends PopupMenuEntry<Never> {
  const PopupMenuKeyboardFocus({super.key});

  /// [items] with this entry in front, or [items] as they are when empty.
  static List<PopupMenuEntry<T>> forItems<T>(List<PopupMenuEntry<T>> items) =>
      items.isEmpty ? items : [const PopupMenuKeyboardFocus(), ...items];

  @override
  double get height => 0;

  @override
  bool represents(void value) => false;

  @override
  State<PopupMenuKeyboardFocus> createState() => _PopupMenuKeyboardFocusState();
}

class _PopupMenuKeyboardFocusState extends State<PopupMenuKeyboardFocus> {
  /// The menu route's own scope. Its key handler is the one place every key
  /// pressed on an item passes, and an entry cannot wrap its sibling items.
  FocusScopeNode? _menuScope;
  FocusOnKeyEventCallback? _menuScopeOnKeyEvent;

  @override
  void initState() {
    super.initState();
    // The items attach their focus nodes during this same build, so the
    // first one can only be found once the frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final menuScope = FocusScope.of(context);
      if (menuScope.focusedChild == null) menuScope.nextFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final menuScope = FocusScope.of(context);
    if (menuScope == _menuScope) return;
    _releaseMenuScope();
    _menuScope = menuScope;
    _menuScopeOnKeyEvent = menuScope.onKeyEvent;
    menuScope.onKeyEvent = _onKeyEvent;
  }

  @override
  void dispose() {
    _releaseMenuScope();
    super.dispose();
  }

  void _releaseMenuScope() {
    if (_menuScope?.onKeyEvent == _onKeyEvent) {
      _menuScope!.onKeyEvent = _menuScopeOnKeyEvent;
    }
    _menuScope = null;
    _menuScopeOnKeyEvent = null;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  KeyEventResult _onKeyEvent(FocusNode menuScope, KeyEvent event) {
    final key = event.logicalKey;
    // Enter held a moment too long on the button repeats after the menu has
    // opened. With an item now focused, the repeat would choose it.
    if (event is KeyRepeatEvent && _activationKeys.contains(key)) {
      return KeyEventResult.handled;
    }
    final isDown = key == LogicalKeyboardKey.arrowDown;
    final isUp = key == LogicalKeyboardKey.arrowUp;
    if (!isDown && !isUp) {
      return _menuScopeOnKeyEvent?.call(menuScope, event) ??
          KeyEventResult.ignored;
    }
    if (event is! KeyUpEvent) {
      // The menu's route cycles, so Down on the last item reaches the first.
      if (isDown) {
        menuScope.nextFocus();
      } else {
        menuScope.previousFocus();
      }
    }
    return KeyEventResult.handled;
  }

  static final _activationKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };
}
