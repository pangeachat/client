import 'package:flutter/material.dart';

import 'package:badges/badges.dart' as b;

import 'package:fluffychat/l10n/l10n.dart';

/// A numbered badge on the corner of [child]: the one shape every count in the
/// navigation wears, so an unread count and a course's number differ by colour
/// and by what they sit on, not by size or place. Hidden at zero.
class CountBadge extends StatelessWidget {
  final int count;
  final Color badgeColor;
  final Color textColor;

  /// What a screen reader says for the badge, given the text it shows.
  final String Function(String countText) semanticsLabel;
  final b.BadgePosition? position;
  final Widget? child;

  const CountBadge({
    super.key,
    required this.count,
    required this.badgeColor,
    required this.textColor,
    required this.semanticsLabel,
    this.position,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final countText = count < 100
        ? count.toString()
        : L10n.of(context).unreadPlus;
    return b.Badge(
      badgeStyle: b.BadgeStyle(
        padding: const EdgeInsetsGeometry.all(1),
        badgeColor: badgeColor,
        elevation: 4,
        borderSide: BorderSide(
          color: Theme.of(context).colorScheme.surface,
          width: 2,
        ),
      ),
      badgeContent: SizedBox(
        width: 15,
        height: 15,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            countText,
            semanticsLabel: semanticsLabel(countText),
            style: TextStyle(color: textColor, fontSize: 12),
          ),
        ),
      ),
      showBadge: count != 0,
      badgeAnimation: const b.BadgeAnimation.scale(),
      position: position ?? b.BadgePosition.bottomEnd(),
      child: child,
    );
  }
}
