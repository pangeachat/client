import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';

class ActivityRolesEvent extends StatelessWidget {
  final Event event;
  const ActivityRolesEvent({super.key, required this.event});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Set<ActivityRoleModel> difference = {};
    Set<ActivityRoleModel> previousRoles = {};
    try {
      final currentRoles = (event.content['roles'] as Map<String, dynamic>)
          .values
          .map((v) => ActivityRoleModel.fromJson(v))
          .toSet();

      previousRoles =
          (event.prevContent?['roles'] as Map<String, dynamic>?)?.values
              .map((v) => ActivityRoleModel.fromJson(v))
              .toSet() ??
          {};

      difference = currentRoles.difference(previousRoles);
    } catch (e, s) {
      // Runs on every build of the timeline row, so once per session.
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'activity-roles-event-parse',
          e: e,
          s: s,
          data: {'eventId': event.eventId, 'roomId': event.room.id},
        ),
      );
    }

    if (difference.isEmpty) {
      return const SizedBox();
    }

    return Column(
      children: difference.map((role) {
        final user = event.room.getParticipants().firstWhereOrNull(
          (u) => u.id == role.userId,
        );

        final displayName =
            user?.localizedDisplayname(L10n.of(context)) ??
            role.userId.localpart ??
            role.userId;

        // Same-seat, same-holder only: a vacated seat reclaimed by another
        // user is a fresh claim, not that user rejoining.
        final previous = previousRoles.firstWhereOrNull(
          (r) => r.id == role.id && r.userId == role.userId,
        );

        final message = role.stateEventMessage(
          displayName,
          L10n.of(context),
          previous: previous,
        );
        if (message == null) {
          return const SizedBox();
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
          child: Center(
            child: Material(
              color: theme.colorScheme.surface.withAlpha(128),
              borderRadius: BorderRadius.circular(AppConfig.borderRadius / 3),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 4.0,
                ),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    decoration: event.redacted
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}
