import 'package:flutter/material.dart';

import 'package:badges/badges.dart' as b;

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/attention_badges/count_badge.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// The course's number: how many things wait in a course, on its picture and
/// on the navigation icons that lead to it (attention-badges.instructions.md).
/// Gold, the colour an invitation already wears, so it is not read as the
/// purple count of unread chats.
class CourseNumberBadge extends StatelessWidget {
  final int number;
  final b.BadgePosition? position;
  final Widget? child;

  const CourseNumberBadge({
    super.key,
    required this.number,
    this.position,
    this.child,
  });

  @override
  Widget build(BuildContext context) => CountBadge(
    count: number,
    badgeColor: Theme.of(context).pangea.goldFixedDim,
    textColor: Theme.of(context).pangea.onGoldFixed,
    semanticsLabel: L10n.of(context).courseNumberLabel,
    position: position,
    child: child,
  );
}
