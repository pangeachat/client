import 'dart:async';
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/world/settings_page_enum.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';

/// The step after a course join. When the course requires sharing analytics,
/// its teachers are added to the learner's analytics room without asking, and
/// a snackbar says so, linking to the list of shared courses in Learning
/// settings (course-analytics-access.instructions.md, "Told, not asked").
class JoinRoomAnalyticsAccessHandler {
  final JoinResponse joinResponse;
  final Room room;

  const JoinRoomAnalyticsAccessHandler(this.joinResponse, this.room);

  /// The joined room's id. There is no question to decline, so a caller
  /// always carries on into the room.
  Future<String> handle(BuildContext context) async {
    // A teacher joining their own course shares nothing with themselves.
    if (room.requiresMyAnalytics && !await _serverMadeTeacher()) {
      // In the background: landing in the course does not wait on the grant,
      // which reports its own failures.
      unawaited(room.client.grantInstructorsAnalyticsAccess(room.id));
      if (context.mounted) showAnalyticsSharedSnackbar(context, room);
    }
    return room.id;
  }

  /// How long landing in the course waits to hear the account's role from the
  /// server. The client's own request limit is far longer.
  @visibleForTesting
  static Duration serverRoleWait = const Duration(seconds: 5);

  /// Whether the server holds the account at admin level in a room it said
  /// the account was already in, though the local room does not yet: asked of
  /// the server, whose answer came after it set the level
  /// ([JoinResponse.alreadyJoined]). A read that fails or runs past
  /// [serverRoleWait] is reported and leaves the local room's word standing.
  Future<bool> _serverMadeTeacher() async {
    if (!joinResponse.alreadyJoined) return false;
    try {
      final powerLevels = await room.client
          .getRoomStateWithKey(room.id, EventTypes.RoomPowerLevels, '')
          .timeoutNamed(serverRoleWait, 'GET room power levels after join');
      final level =
          powerLevels.tryGetMap<String, Object?>(
            'users',
          )?[room.client.userID] ??
          powerLevels['users_default'];
      return level is int && level >= SpaceConstants.powerLevelOfAdmin;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {"joining_room_id": room.id});
      return false;
    }
  }

  /// Every join caller runs [handle] on the local room, so a join that outran
  /// sync skipped it. Runs it once the room lands, on the app's navigator.
  static Future<void> handleOnceSynced(
    Client client,
    String roomId, {
    @visibleForTesting BuildContext? Function()? navigatorContext,
  }) async {
    try {
      // Any later sync, not one naming the room: it may land before this
      // listens, and would not be named again.
      Room? joinedRoom() {
        final room = client.getRoomById(roomId);
        return room?.membership == Membership.join ? room : null;
      }

      if (joinedRoom() == null) {
        await client.onSync.stream.firstWhere((_) => joinedRoom() != null);
      }
      final room = joinedRoom()!;
      if (!room.isSpace || !room.requiresMyAnalytics) return;

      unawaited(client.grantInstructorsAnalyticsAccess(roomId));
      final context = (navigatorContext ?? _appNavigatorContext)();
      if (context != null && context.mounted) {
        showAnalyticsSharedSnackbar(context, room);
      }
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {"joining_room_id": roomId});
    }
  }

  static BuildContext? _appNavigatorContext() =>
      FluffyChatApp.router.routerDelegate.navigatorKey.currentContext;
}

/// In a window shorter than this (a phone on its side), a snackbar above the
/// bottom menu hides the course behind it. [FluffyThemes.isShortScreen] starts
/// too early: a small phone held upright has the room.
const double _minHeightAboveMenu = 480.0;

/// Tells the learner their teachers in [course] can now see their learning
/// progress, with a button to the shared-courses list in Learning settings. It
/// stays until they close it. The button is in the content, below the message:
/// a [SnackBarAction] takes 40% of the width from the message (#10143).
void showAnalyticsSharedSnackbar(BuildContext context, Room course) {
  // An accepted invitation sends the app navigator's context, whose messenger
  // has no page to show on until the learner signs out.
  final messenger =
      WorkspaceShell.messengerKey.currentState ??
      ScaffoldMessenger.maybeOf(context);
  // A dialog's context cannot read GoRouterState; the router's own URI is the
  // same location.
  final router = GoRouter.maybeOf(context);
  if (messenger == null) return;
  final l10n = L10n.of(context);
  final message = l10n.analyticsSharedOnJoin(
    course.getLocalizedDisplayname(MatrixLocals(l10n)),
  );
  // Snackbars cover a phone's bottom menu. This one stays, so it sits above the
  // menu, with Material's margin on the other sides.
  final aboveMenu =
      !FluffyThemes.isColumnMode(context) &&
      MediaQuery.heightOf(context) >= _minHeightAboveMenu;
  messenger.showSnackBarAnnounced(
    SnackBar(
      persist: true,
      showCloseIcon: true,
      behavior: SnackBarBehavior.floating,
      margin: aboveMenu
          ? const EdgeInsets.fromLTRB(
              15.0,
              5.0,
              15.0,
              WorkspaceShell.phoneMenuReserve,
            )
          : null,
      content: Stack(
        clipBehavior: Clip.none,
        children: [
          // Takes the taps that miss the buttons. On web with the semantics
          // tree on, they reached the control behind the snackbar. It outgrows
          // the content to the snackbar's edges, which clip it.
          Positioned(
            left: -64.0,
            top: -64.0,
            right: -64.0,
            bottom: -64.0,
            child: Semantics(
              container: true,
              hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8.0,
            children: [
              Text(message),
              if (router != null)
                OutlinedButton(
                  onPressed: () {
                    messenger.hideCurrentSnackBar();
                    router.go(
                      WorkspaceNav.openSettings(
                        router.routeInformationProvider.value.uri,
                        page: SettingsPageEnum.learning.name,
                      ),
                    );
                  },
                  child: Text(l10n.learningSettings),
                ),
            ],
          ),
        ],
      ),
    ),
    announcement: message,
  );
}
