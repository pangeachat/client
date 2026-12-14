import 'package:flutter/material.dart';

import 'package:fluffychat/widgets/pangea_search_bar.dart';

/// The search field inside a dropdown_button2 menu. It takes focus once the
/// menu has finished opening, not on its first frame.
///
/// While the menu opens, dropdown_button2 moves focus back to its button
/// (a delayed requestFocus). With `autofocus`, that steal can land after the
/// web engine has focused the field's input: focus returns to the field in
/// the same frame, but the engine never focuses the input again, so typing
/// does nothing until the field is clicked (#8973).
class DropdownSearchBar extends StatefulWidget {
  final TextEditingController controller;
  final String labelText;

  const DropdownSearchBar({
    super.key,
    required this.controller,
    required this.labelText,
  });

  @override
  State<DropdownSearchBar> createState() => _DropdownSearchBarState();
}

class _DropdownSearchBarState extends State<DropdownSearchBar> {
  final FocusNode _focusNode = FocusNode();
  Animation<double>? _routeAnimation;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (animation == _routeAnimation) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = animation;
    if (animation == null || animation.isCompleted) {
      _focusNode.requestFocus();
    } else {
      animation.addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (!status.isCompleted) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    if (mounted) _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PangeaSearchBar(
      labelText: widget.labelText,
      focusNode: _focusNode,
      controller: widget.controller,
    );
  }
}
