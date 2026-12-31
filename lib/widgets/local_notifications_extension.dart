import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:desktop_notifications/desktop_notifications.dart';
import 'package:image/image.dart';
import 'package:matrix/matrix.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/join_codes/knock_notification_utils.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/notifications/app_in_front_rule.dart';
import 'package:fluffychat/features/notifications/enable_notifications_dialog.dart';
import 'package:fluffychat/features/notifications/notifications_request_repo.dart';
import 'package:fluffychat/features/notifications/suggest_mobile_dialog.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';

extension LocalNotificationsExtension on MatrixState {
  static final html.AudioElement _audioPlayer = html.AudioElement()
    ..src = 'assets/assets/sounds/notification.ogg'
    ..load();

  void showLocalNotification(Event event) async {
    final roomId = event.room.id;
    if (staysQuietWhileAppInFront(
      event: event,
      appInFront: appIsInFront(),
      activeRoomId: activeRoomId,
    )) {
      return;
    }

    final title = event.room.getLocalizedDisplayname(
      MatrixLocals(L10n.of(context)),
    );
    // #Pangea
    // final body = await event.calcLocalizedBody(
    //   MatrixLocals(L10n.of(context)),
    //   withSenderNamePrefix:
    //       !event.room.isDirectChat ||
    //       event.room.lastEvent?.senderId == client.userID,
    //   plaintextBody: true,
    //   hideReply: true,
    //   hideEdit: true,
    //   removeMarkdown: true,
    // );
    final body = isKnockAcceptedInviteForClient(event: event, client: client)
        ? L10n.of(context).knockAccepted
        : await event.calcLocalizedBody(
            MatrixLocals(L10n.of(context)),
            withSenderNamePrefix:
                !event.room.isDirectChat ||
                event.room.lastEvent?.senderId == client.userID,
            plaintextBody: true,
            hideReply: true,
            hideEdit: true,
            removeMarkdown: true,
          );
    // Pangea#

    if (kIsWeb) {
      // #Pangea
      if (!html.Notification.supported ||
          html.Notification.permission != 'granted') {
        return;
      }
      // Pangea#
      final avatarUrl = event.senderFromMemoryOrFallback.avatarUrl;
      Uri? thumbnailUri;

      if (avatarUrl != null && client.canDownloadMxc(avatarUrl)) {
        const size = 128;
        const thumbnailMethod = ThumbnailMethod.crop;
        // Pre-cache so that we can later just set the thumbnail uri as icon:
        try {
          await client.downloadMxcCached(
            avatarUrl,
            width: size,
            height: size,
            thumbnailMethod: thumbnailMethod,
            isThumbnail: true,
            rounded: true,
          );
        } catch (e, s) {
          Logs().d('Unable to pre-download avatar for web notification', e, s);
        }

        thumbnailUri = await avatarUrl.getThumbnailUri(
          client,
          width: size,
          height: size,
          method: thumbnailMethod,
        );
      }

      // #Pangea
      _audioPlayer.volume = AppSettings.volume.value;
      // Pangea#
      // silent-ok: the browser refuses the sound until the learner has
      // interacted with the page, and older Safari cannot play .ogg; the
      // notification below still shows (#9666).
      _audioPlayer.play().catchError((Object e) {
        Logs().d('Notification sound refused by the browser', e);
      });

      // #Pangea
      try {
        // Pangea#
        html.Notification(
          title,
          body: body,
          icon: thumbnailUri?.toString(),
          tag: event.room.id,
        );
        // #Pangea
      } catch (e, s) {
        if (isNotificationConstructorRefusal(e)) {
          // silent-ok: Chrome on Android allows page notifications only
          // through a service worker registration, and the web build
          // registers none (--pwa-strategy=none), so there is nothing to show
          // it with. The learner's phone never showed these (CLIENT-EV5).
          Logs().d('Browser refused a page notification', e);
        } else {
          ErrorHandler.logError(e: e, s: s, data: {'roomId': event.room.id});
        }
      }
      // Pangea#
    } else if (Platform.isLinux) {
      final avatarUrl = event.room.avatar;
      final hints = [NotificationHint.soundName('message-new-instant')];

      if (avatarUrl != null && client.canDownloadMxc(avatarUrl)) {
        const size = notificationAvatarDimension;
        const thumbnailMethod = ThumbnailMethod.crop;
        // Pre-cache so that we can later just set the thumbnail uri as icon:
        final data = await client.downloadMxcCached(
          avatarUrl,
          width: size,
          height: size,
          thumbnailMethod: thumbnailMethod,
          isThumbnail: true,
          rounded: true,
        );

        final image = decodeImage(data);
        if (image != null) {
          final realData = image.getBytes(order: ChannelOrder.rgba);
          hints.add(
            NotificationHint.imageData(
              image.width,
              image.height,
              realData,
              hasAlpha: true,
              channels: 4,
            ),
          );
        }
      }
      final notification = await linuxNotifications!.notify(
        title,
        body: body,
        replacesId: linuxNotificationIds[roomId] ?? 0,
        appName: AppSettings.applicationName.value,
        appIcon: 'fluffychat',
        actions: [
          NotificationAction(
            DesktopNotificationActions.openChat.name,
            L10n.of(context).openChat,
          ),
          NotificationAction(
            DesktopNotificationActions.seen.name,
            L10n.of(context).markAsRead,
          ),
        ],
        hints: hints,
      );
      notification.action.then((actionStr) {
        var action = DesktopNotificationActions.values.singleWhereOrNull(
          (a) => a.name == actionStr,
        );
        if (action == null && actionStr == "default") {
          action = DesktopNotificationActions.openChat;
        }
        switch (action!) {
          case DesktopNotificationActions.seen:
            event.room.setReadMarker(
              event.eventId,
              mRead: event.eventId,
              public: AppSettings.sendPublicReadReceipts.value,
            );
            break;
          case DesktopNotificationActions.openChat:
            setActiveClient(event.room.client);

            FluffyChatApp.router.go(
              WorkspaceNav.openRoomById(
                FluffyChatApp.router.routeInformationProvider.value.uri,
                event.room.id,
              ),
            );
            break;
        }
      });
      linuxNotificationIds[roomId] = notification.id;
    }
  }

  // #Pangea
  Future<bool> get notificationsEnabled {
    return kIsWeb
        ? Future.value(
            html.Notification.supported &&
                html.Notification.permission == 'granted',
          )
        : Permission.notification.isGranted;
  }

  Future<void> requestNotificationPermission() async {
    try {
      if (kIsWeb) {
        if (html.Notification.supported) {
          await html.Notification.requestPermission();
        }
      } else {
        final status = await Permission.notification.request();
        if (status.isGranted) {
          // Notification permissions granted
        } else if (status.isDenied) {
          // Notification permissions denied
        } else if (status.isPermanentlyDenied) {
          // Notification permissions permanently denied, open app settings
          await openAppSettings();
        }
      }

      notifPermissionNotifier.value = notifPermissionNotifier.value + 1;
    } catch (e, s) {
      final permission = await notificationsEnabled;
      ErrorHandler.logError(e: e, s: s, data: {'permission': permission});
    }
  }

  /// True from the prompt opening until its answer is saved. The app shell
  /// and a course's page can both ask at once, and the system's own
  /// permission dialog is no route, so [OpenDialogs] cannot see it.
  static bool _notificationsPromptOpen = false;

  /// Whether the "turn on notifications" prompt is due: notifications are off,
  /// the prompt is not already open, and this account has not been asked on
  /// this device within [NotificationsRequestRepo.requestInterval].
  Future<bool> notificationsPromptDue() async {
    if (_notificationsPromptOpen) return false;
    final enabled = await notificationsEnabled;
    if (enabled) return false;

    final userId = client.userID;
    if (userId == null) {
      ErrorHandler.logError(
        e: 'User ID is null when trying to check notification request timestamp',
        data: {'client_user_id': client.userID},
        level: SentryLevel.warning,
      );
      return false;
    }

    return NotificationsRequestRepo.canShowRequest(userId);
  }

  /// Opens the "turn on notifications" prompt with no wait before the dialog,
  /// so whatever the caller checked is still true when it opens. Callers ask
  /// [notificationsPromptDue] first.
  Future<void> openNotificationsPrompt(BuildContext context) async {
    if (_notificationsPromptOpen) return;
    _notificationsPromptOpen = true;
    try {
      final result = await showDialog<OkCancelResult>(
        context: context,
        barrierDismissible: false,
        builder: (context) =>
            kIsWeb ? SuggestMobileDialog() : EnableNotificationsDialog(),
      );

      if (result == OkCancelResult.ok) {
        await requestNotificationPermission();
      }

      final userId = client.userID;
      if (userId == null) return; // signed out while the dialog was open
      await NotificationsRequestRepo.updateRequestTimestamp(userId);
    } finally {
      _notificationsPromptOpen = false;
    }
  }

  Future<void> showEnableNotificationsDialog(BuildContext context) async {
    if (!await notificationsPromptDue()) return;
    // The page that asked may have closed during the checks above (#9528).
    if (!context.mounted) return;
    await openNotificationsPrompt(context);
  }

  // Pangea#
}

enum DesktopNotificationActions { seen, openChat }

// #Pangea
/// Whether [error] is a browser refusing `new Notification(...)` outright, as
/// Chrome on Android does: it only shows notifications through
/// `ServiceWorkerRegistration.showNotification()`.
bool isNotificationConstructorRefusal(Object error) {
  final message = error.toString();
  return message.contains("Failed to construct 'Notification'") &&
      message.contains('Illegal constructor');
}

// Pangea#
