import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_jump_button.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_diamond_row.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';

/// A live session's title row (#9929): the media button at the start and the
/// goal diamonds centred where a chat's name would be. Tapping the diamonds
/// opens and closes the goal list, as the band's chevron does.
///
/// The media button shows "Go to photo" / "Go to video" while that fits
/// beside the diamonds, and shrinks to its thumbnail when it doesn't. The
/// diamonds are always mounted, so they are the fly-up target
/// ([GoalStarAnimation]).
class ActivityGoalTitle extends StatelessWidget {
  final Room room;
  final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;
  final ValueNotifier<bool> visibilityNotifier;
  final void Function(bool) setShowDropdown;
  final VoidCallback onJumpToMedia;

  const ActivityGoalTitle({
    super.key,
    required this.room,
    required this.activeGoalNotifier,
    required this.visibilityNotifier,
    required this.setShowDropdown,
    required this.onJumpToMedia,
  });

  static const double _gap = 8.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([activeGoalNotifier, visibilityNotifier]),
    builder: (context, _) {
      final l10n = L10n.of(context);
      final model = GoalHeaderModel(
        room,
        activeGoalOverride: activeGoalNotifier.value,
      );
      final goals = model.goals;
      final activeId = model.ownRoleDone ? null : model.activeGoal?.id;
      final label = room.activityPlan?.heroIsPlayable == true
          ? l10n.goToVideo
          : l10n.goToPhoto;

      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final diamondsWidth = GoalDiamondRow.widthFor(goals.length);
          final fullWidth = ActivityMediaJumpButton.widthFor(
            context,
            label: label,
          );
          final compact = fullWidth + _gap + diamondsWidth > width;
          final buttonWidth = compact
              ? ActivityMediaJumpButton.compactWidth
              : fullWidth;
          // Centred in the whole row while the button leaves room for that;
          // otherwise centred in what the button leaves.
          final trueCentre = (width - diamondsWidth) / 2 >= buttonWidth + _gap;

          final button = ActivityMediaJumpButton(
            room: room,
            onJumpToMedia: onJumpToMedia,
            compact: compact,
          );
          final diamonds = goals.isEmpty
              ? const SizedBox.shrink()
              : Tooltip(
                  message: l10n.goals,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12.0),
                    onTap: () => setShowDropdown(!visibilityNotifier.value),
                    child: GoalDiamondRow(
                      goals: goals,
                      isGoalCompleted: model.isGoalCompleted,
                      activeGoalId: activeId,
                      isStarTarget: true,
                    ),
                  ),
                );

          return SizedBox(
            width: width,
            child: trueCentre
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: button,
                      ),
                      diamonds,
                    ],
                  )
                : Row(
                    children: [
                      button,
                      const SizedBox(width: _gap),
                      Expanded(child: Center(child: diamonds)),
                    ],
                  ),
          );
        },
      );
    },
  );
}
