import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/pangea/spaces/load_participants_builder.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';

class ActivityParticipantList extends StatelessWidget {
  final ActivityPlanModel activity;
  final Room? room;
  final Room? course;
  final Function(String)? onTap;
  final Map<String, ActivityRoleModel> assignedRoles;

  final bool Function(String)? canSelect;
  final bool Function(String)? isSelected;
  final bool Function(String)? isShimmering;
  final double Function(ActivityRoleModel?)? getOpacity;
  final bool Function(String)? showStarsCard;
  final Set<String> Function(String)? completedGoalsForRole;

  /// See [ActivityParticipantIndicator.nameUnderAvatar].
  final bool nameUnderAvatar;

  /// Tutorial target id for the role grid, or null when this mount isn't the
  /// claimant — the activity summary renders this same list and never claims
  /// it ([TutorialTarget]).
  final String? tutorialTargetId;

  /// See [TutorialTarget.onMounted]; forwarded so the grid arriving late (the
  /// mobile sheet expanding) re-asks the tutorial trigger.
  final VoidCallback? onTutorialTargetMounted;

  const ActivityParticipantList({
    super.key,
    required this.activity,
    required this.assignedRoles,
    this.room,
    this.course,
    this.onTap,
    this.canSelect,
    this.isSelected,
    this.isShimmering,
    this.getOpacity,
    this.showStarsCard,
    this.completedGoalsForRole,
    this.nameUnderAvatar = false,
    this.tutorialTargetId,
    this.onTutorialTargetMounted,
  });

  @override
  Widget build(BuildContext context) {
    return LoadParticipantsBuilder(
      room: room,
      builder: (context, participants) {
        final theme = Theme.of(context);
        final availableRoles = activity.roles.values.sorted(
          (a, b) => a.id.compareTo(b.id),
        );

        final remainingMembers = participants.participants.where(
          (p) =>
              !assignedRoles.values.any((r) => r.userId == p.id) &&
              p.id != BotName.byEnvironment,
        );

        bool selectable(String id) => canSelect?.call(id) ?? true;
        final offeredIds = [
          if (onTap != null)
            for (final role in availableRoles)
              if (selectable(role.id)) role.id,
        ];

        return TutorialTarget(
          targetId: tutorialTargetId,
          onMounted: onTutorialTargetMounted,
          child: Column(
            spacing: 12.0,
            mainAxisSize: MainAxisSize.min,
            children: [
              // One Tab stop, with the arrow keys moving between the roles on
              // offer.
              RovingFocusGroup(
                ids: offeredIds,
                selectedId: offeredIds.firstWhereOrNull(
                  (id) => isSelected?.call(id) ?? false,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const minItemWidth = 125.0;

                    // A roleless plan is a content bug (logged loudly upstream in
                    // activity_v2_mapper). Guard the layout math so it degrades to
                    // an empty grid instead of crashing the whole canvas: with no
                    // roles, rows == 0 and `length / rows` is 0/0 == NaN, and
                    // NaN.ceil() throws "Unsupported operation: NaN". A window a
                    // few pixels wide leaves no width, and dividing by it gives
                    // Infinity, which throws the same way.
                    final rows =
                        availableRoles.isEmpty || constraints.maxWidth == 0
                        ? 0
                        : (availableRoles.length /
                                  (constraints.maxWidth / minItemWidth))
                              .ceil();

                    final entriesPerRow = rows == 0
                        ? 0
                        : (availableRoles.length / rows).ceil();

                    return Column(
                      spacing: 8.0,
                      children: List.generate(rows, (rowIndex) {
                        final entries = availableRoles
                            .skip(rowIndex * entriesPerRow)
                            .take(entriesPerRow)
                            .toList();

                        const gap = 8.0;
                        final minHeight = !nameUnderAvatar
                            ? 0.0
                            : ActivityParticipantIndicator.rowHeight(
                                context,
                                names: entries.map((role) => role.name),
                                cardWidth:
                                    (constraints.maxWidth -
                                        gap * (entries.length - 1)) /
                                    entries.length,
                                seatTaken: entries.any(
                                  (role) =>
                                      assignedRoles.containsKey(role.id) ||
                                      (isSelected?.call(role.id) ?? false),
                                ),
                                showsGoals: entries.any(
                                  (role) =>
                                      role.allGoals.isNotEmpty &&
                                      (showStarsCard?.call(role.id) ?? false),
                                ),
                              );

                        return Row(
                          spacing: gap,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: entries.map((availableRole) {
                            final selected = isSelected != null
                                ? isSelected!(availableRole.id)
                                : false;

                            final assignedRole =
                                assignedRoles[availableRole.id] ??
                                (selected
                                    ? ActivityRoleModel(
                                        id: availableRole.id,
                                        userId: Matrix.of(
                                          context,
                                        ).client.userID!,
                                        role: availableRole.name,
                                      )
                                    : null);

                            final User? user =
                                participants.participants.firstWhereOrNull(
                                  (u) => u.id == assignedRole?.userId,
                                ) ??
                                course?.getParticipants().firstWhereOrNull(
                                  (u) => u.id == assignedRole?.userId,
                                );

                            final shimmering = isShimmering != null
                                ? isShimmering!(availableRole.id)
                                : false;

                            final starsMode =
                                showStarsCard != null &&
                                showStarsCard!(availableRole.id);

                            return Expanded(
                              child: ActivityParticipantIndicator(
                                name: availableRole.name,
                                userId: assignedRole?.userId,
                                opacity: getOpacity != null
                                    ? getOpacity!(assignedRole)
                                    : 1.0,
                                user: user,
                                onTap: offeredIds.contains(availableRole.id)
                                    ? () => onTap!(availableRole.id)
                                    : null,
                                selected: selected,
                                selectable: selectable(availableRole.id),
                                rovingId: availableRole.id,
                                shimmer: shimmering,
                                room: room,
                                nameUnderAvatar: nameUnderAvatar,
                                minHeight: minHeight,
                                goals: starsMode
                                    ? availableRole.allGoals
                                    : null,
                                completedGoalIds: starsMode
                                    ? completedGoalsForRole?.call(
                                        availableRole.id,
                                      )
                                    : null,
                              ),
                            );
                          }).toList(),
                        );
                      }),
                    );
                  },
                ),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12.0,
                runSpacing: 12.0,
                children: remainingMembers.map((member) {
                  return InkWell(
                    onTap: () => showMemberActionsPopupMenu(
                      context: context,
                      user: member,
                      room: room,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(18.0),
                      ),
                      padding: const EdgeInsets.all(4.0),
                      // Only the avatar fades to say "here, but not in the
                      // activity": fading the name as well halved its contrast
                      // against the fill.
                      child: Row(
                        spacing: 4.0,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Opacity(
                            opacity: 0.5,
                            child: Avatar(
                              size: 18.0,
                              mxContent: member.avatarUrl,
                              name: member.localizedDisplayname(
                                L10n.of(context),
                              ),
                              userId: member.id,
                            ),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 80.0),
                            child: Text(
                              member.localizedDisplayname(L10n.of(context)),
                              style: TextStyle(
                                fontSize: 12.0,
                                color: theme.colorScheme.onSecondaryContainer,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        );
      },
    );
  }
}
