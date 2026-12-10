import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';

/// Shared layout metrics, colour and motion for the goal header: the chat's
/// band and pull-down, and the start page's goals.
class GoalHeaderConstants {
  /// The colour a goal header's band and its open list share (#9929): the
  /// app bar's own, so the goal line reads as one header with the diamonds
  /// above it. Gold once every goal is earned.
  static Color bandColor(ThemeData theme, {required bool isComplete}) {
    final base = theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;
    return isComplete
        ? Color.alphaBlend(theme.pangea.goldFixedDim.withAlpha(40), base)
        : base;
  }

  /// How long the goal list takes to open and close, and its easing: slower
  /// than the app's default so the list settles rather than snaps (#9929).
  static const Duration openDuration = Duration(milliseconds: 400);
  static const Curve openCurve = Curves.easeInOutCubic;

  /// The band's text: the current goal, or "Goals" while the list is open.
  static const TextStyle bandLabelStyle = TextStyle(
    fontSize: 14.0,
    height: 1.2,
    fontWeight: FontWeight.w600,
  );

  /// The width of each side slot in the goal band: the session's XP at its
  /// end (#9559), mirrored at its start so the text between stays centred.
  /// A longer total scales down to fit.
  static const double xpSlot = 76.0;

  /// Max height of the goal list's scrolling portion: room for ~4 two-line
  /// rows, so a 4-goal list never scrolls however long each goal is.
  static const double goalsScrollMaxHeight = 250.0;

  /// The margin around a minimized call docked under the goal header
  /// ([DockedCallTile]): tighter on a phone, where the chat has least room.
  static double dockedCallMargin(BuildContext context) =>
      FluffyThemes.isColumnMode(context) ? 8.0 : 4.0;
}
