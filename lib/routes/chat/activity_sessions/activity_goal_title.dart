import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_jump_button.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_diamond_row.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';

/// A live session's title row (#9929): the media button at the start and the
/// goal diamonds centred where a chat's name would be. Tapping the diamonds
/// opens and closes the goal list, as the band does.
///
/// The diamonds are always mounted, so an earned goal is celebrated at
/// them: its XP bursts from its diamond.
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
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final diamondsWidth = GoalDiamondRow.widthFor(
            goals.length,
            hasActive: activeId != null,
          );
          // Centred in the whole row while the button leaves room for that;
          // otherwise centred in what the button leaves.
          final trueCentre =
              (width - diamondsWidth) / 2 >=
              ActivityMediaJumpButton.width + _gap;

          final button = ActivityMediaJumpButton(
            room: room,
            onJumpToMedia: onJumpToMedia,
          );
          final goalsLabel = (room.activityMode ?? ActivityMode.roleplay)
              .goalsLabel(l10n);
          final diamonds = goals.isEmpty
              ? const SizedBox.shrink()
              : Tooltip(
                  message: goalsLabel,
                  child: FocusRingTapTarget(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12.0),
                    ),
                    label: goalsLabel,
                    expanded: visibilityNotifier.value,
                    onTap: () => setShowDropdown(!visibilityNotifier.value),
                    child: GoalDiamondRow(
                      goals: goals,
                      isGoalCompleted: model.isGoalCompleted,
                      fillFor: model.fillFor,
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
