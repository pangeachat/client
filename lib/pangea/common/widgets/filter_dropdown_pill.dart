import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

/// One option in a filter pill's dropdown: its [label], whether it is the current
/// [selected] value (shown with a check), and the [onSelected] action.
class FilterMenuEntry {
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  /// An optional leading glyph — the status entries carry their
  /// [ActivityPinState.icon] so the dropdown matches the map pins.
  final IconData? icon;
  const FilterMenuEntry({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
  });
}

/// How a [FilterDropdownPill] is drawn.
enum FilterDropdownPillVariant {
  /// A small outlined chip that floats over the map; a leading check marks a
  /// picked value.
  chip,

  /// Sized and filled like the course lists' language dropdown, to sit in the
  /// same row as it (#9409). The fill alone marks a picked value.
  field,
}

/// A single filter category rendered as a pill that opens its option [entries]
/// in a dropdown anchored beneath it. [active] (a specific value is selected)
/// fills the pill light-purple with a leading check; otherwise it is a plain
/// white "All …" pill. [icon] is an optional category glyph shown on the pill
/// when active (the party-size people icon).
///
/// Built on [MenuAnchor] + [MenuItemButton] rather than PopupMenuButton
/// (#8724 review): the popup-menu route opened without moving focus into the
/// menu, leaving a keyboard or VoiceOver user no visible way to reach its
/// items or close it. Here the first item takes focus the moment the menu
/// opens, arrows rove the items, Enter selects, and Escape closes with focus
/// returned to the pill. The pill itself is a [FocusRingTapTarget], which
/// also gives it the gold focus ring PopupMenuButton's opaque child swallowed.
class FilterDropdownPill extends StatefulWidget {
  final String label;
  final Widget? icon;
  final bool active;
  final List<FilterMenuEntry> entries;
  final FilterDropdownPillVariant variant;

  /// The pill's accessible name, for a [label] that does not say what it
  /// filters by on its own (a bare "B2"). Null reads the visible label.
  final String? semanticLabel;

  /// Lets the label wrap inside the width the pill is given. Only for a
  /// parent that bounds the pill's width: in a row or a sideways scroller,
  /// which give it unbounded width, this throws.
  final bool wrapLabel;

  const FilterDropdownPill({
    super.key,
    required this.label,
    this.icon,
    required this.active,
    required this.entries,
    this.variant = FilterDropdownPillVariant.chip,
    this.semanticLabel,
    this.wrapLabel = false,
  });

  @override
  State<FilterDropdownPill> createState() => FilterDropdownPillState();
}

class FilterDropdownPillState extends State<FilterDropdownPill> {
  final MenuController _menuController = MenuController();

  /// The pill's focus node, handed to [MenuAnchor.childFocusNode] so closing
  /// the menu (Escape, or selecting an item) returns focus to the pill.
  final FocusNode _buttonFocusNode = FocusNode(debugLabel: 'FilterPill');

  @override
  void dispose() {
    _buttonFocusNode.dispose();
    super.dispose();
  }

  void _toggleMenu() {
    if (_menuController.isOpen) {
      _menuController.close();
    } else {
      _menuController.open();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isField = widget.variant == FilterDropdownPillVariant.field;
    final bg = widget.active
        ? scheme.primaryContainer
        : isField
        ? scheme.surfaceContainerHighest
        : scheme.surface;
    final fg = widget.active
        ? scheme.onPrimaryContainer
        : isField
        ? scheme.onSurface
        : scheme.onSurfaceVariant;
    final label = Text(
      widget.label,
      style: isField
          ? DefaultTextStyle.of(context).style.copyWith(color: fg)
          : theme.textTheme.labelLarge?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
    );

    return MenuAnchor(
      controller: _menuController,
      childFocusNode: _buttonFocusNode,
      menuChildren: [
        for (final e in widget.entries)
          MenuItemButton(
            // Focus lands on the first item as the menu opens, so a keyboard
            // or screen-reader user is IN the menu immediately — arrows move,
            // Enter selects, Escape closes (#8724 review).
            autofocus: e == widget.entries.first,
            onPressed: e.onSelected,
            child: ConstrainedBox(
              // Bound the row so a label longer than the old popup-menu's max
              // width (the ACTFL level titles, long translations) wraps
              // instead of stretching the menu.
              constraints: const BoxConstraints(maxWidth: 260),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    child: e.selected
                        ? Icon(Icons.check, size: 18, color: scheme.primary)
                        : null,
                  ),
                  if (e.icon != null) ...[
                    Icon(e.icon, size: 18, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                  ],
                  Flexible(child: Text(e.label)),
                ],
              ),
            ),
          ),
      ],
      builder: (context, controller, child) => FocusRingTapTarget(
        onTap: _toggleMenu,
        focusNode: _buttonFocusNode,
        label: widget.semanticLabel,
        shape: const StadiumBorder(),
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: widget.active || isField
                  ? Colors.transparent
                  : scheme.outlineVariant,
            ),
          ),
          padding: isField
              ? const EdgeInsets.only(left: 16, right: 8, top: 12, bottom: 12)
              : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.active && !isField) ...[
                Icon(Icons.check, size: 16, color: fg),
                const SizedBox(width: 4),
              ],
              if (widget.icon != null) ...[
                IconTheme.merge(
                  data: IconThemeData(size: 16, color: fg),
                  child: widget.icon!,
                ),
                const SizedBox(width: 4),
              ],
              if (widget.wrapLabel) Flexible(child: label) else label,
              Icon(Icons.arrow_drop_down, size: isField ? 24 : 18, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}
