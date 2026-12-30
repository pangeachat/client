import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_shortcuts_new/flutter_shortcuts_new.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/join_codes/knock_notification_utils.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/features/notifications/app_in_front_rule.dart';
import 'package:fluffychat/features/notifications/notification_avatar_attachment.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';

const notificationAvatarDimension = 128;

Future<void> pushHelper(
  PushNotification notification, {
  Client? client,
  L10n? l10n,
  String? activeRoomId,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  // #Pangea
  Map<String, dynamic>? additionalData,
  // Pangea#
  bool useNotificationActions = true,
}) async {
  try {
    await _tryPushHelper(
      notification,
      client: client,
      l10n: l10n,
      activeRoomId: activeRoomId,
      flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
      // #Pangea
      additionalData: additionalData,
      // Pangea#
      useNotificationActions: useNotificationActions,
    );
  } catch (e, s) {
    Logs().e('Push Helper has crashed! Writing into temporary file', e, s);

    if (fallbackStaysQuietWhileAppInFront(
      pushedEventType: notification.type,
      appInFront: appIsInFront(),
    )) {
      rethrow;
    }

    l10n ??= await lookupL10n(PlatformDispatcher.instance.locale);
    // Awaited, inside its own guard. This fallback fails for exactly the
    // reasons the original show did — an iOS device that will not save the
    // notification, a plugin channel that is gone — and unawaited its
    // rejection surfaced as a SECOND, caller-less unhandled error stacked on
    // the one being rethrown below, so one failed notification reported twice
    // (#9053). The rethrow is what the caller reports; this is best-effort.
    try {
      await flutterLocalNotificationsPlugin.show(
        notification.roomId?.hashCode ?? 0,
        // #Pangea
        // l10n.newMessageInFluffyChat,
        l10n.newMessageInPangeaChat,
        // Pangea#
        l10n.openAppToReadMessages,
        NotificationDetails(
          iOS: const DarwinNotificationDetails(),
          android: AndroidNotificationDetails(
            AppConfig.pushNotificationsChannelId,
            l10n.incomingMessages,
            number: notification.counts?.unread,
            ticker: l10n.unreadChatsInApp(
              AppSettings.applicationName.value,
              (notification.counts?.unread ?? 0).toString(),
            ),
            importance: Importance.high,
            priority: Priority.max,
            shortcutId: notification.roomId,
          ),
        ),
      );
    } catch (fallbackError, fallbackStack) {
      Logs().e(
        'Push Helper fallback notification also failed',
        fallbackError,
        fallbackStack,
      );
    }
    rethrow;
  }
}

Future<void> _tryPushHelper(
  PushNotification notification, {
  Client? client,
  L10n? l10n,
  String? activeRoomId,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  // #Pangea
  Map<String, dynamic>? additionalData,
  // Pangea#
  bool useNotificationActions = true,
}) async {
  final isBackgroundMessage = client == null;
  Logs().v(
    'Push helper has been started (background=$isBackgroundMessage).',
    notification.toJson(),
  );

  if (notification.roomId != null &&
      activeRoomId == notification.roomId &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    Logs().v('Room is in foreground. Stop push helper here.');
    return;
  }

  client ??= (await ClientManager.getClients(
    initialize: false,
    store: await AppSettings.init(),
  )).first;
  final event = await client.getEventByPushNotification(
    notification,
    storeInDatabase: false,
  );

  if (event == null) {
    Logs().v('Notification is a clearing indicator.');
    if (notification.counts?.unread == null ||
        notification.counts?.unread == 0) {
      await flutterLocalNotificationsPlugin.cancelAll();
    } else {
      // Make sure client is fully loaded and synced before dismiss notifications:
      await client.roomsLoading;
      await client.oneShotSync();
      final activeNotifications = await flutterLocalNotificationsPlugin
          .getActiveNotifications();
      for (final activeNotification in activeNotifications) {
        final room = client.rooms.singleWhereOrNull(
          (room) => room.id.hashCode == activeNotification.id,
        );
        if (room == null || !room.isUnreadOrInvited) {
          flutterLocalNotificationsPlugin.cancel(activeNotification.id!);
        }
      }
    }
    return;
  }
  Logs().v('Push helper got notification event of type ${event.type}.');

  // #Pangea
  // Analytics rooms are internal data stores and must never produce a
  // notification, no matter which server path generated the push.
  if (event.room.isAnalyticsRoom) {
    Logs().v('Push message is for an analytics room. Do not display.');
    return;
  }

  // After the clearing branch above: a clearing push carries no event and
  // must still remove notifications while the app is in front.
  if (staysQuietWhileAppInFront(
    event: event,
    appInFront: appIsInFront(),
    activeRoomId: activeRoomId,
  )) {
    Logs().v('App is in front. The badges tell the learner. Do not display.');
    return;
  }

  if (event.type == EventTypes.RoomMember) {
    final membership = event.content.tryGet<String>('membership');
    if (membership == 'invite') {
      Room? room = client.getRoomById(event.room.id);
      if (room == null) {
        await client.waitForRoomInSync(event.room.id, join: true);
        room = client.getRoomById(event.room.id);
        if (room == null) {
          Logs().e(
            'Failed to join room ${event.room.id} after receiving join event',
          );
          // Once per session: this runs for every invite push. In the
          // background isolate Sentry is not started, and a push handled with
          // the app in front returns before here, so this reaches only pushes
          // handled while the app is running but not in front.
          ErrorHandler.logErrorOnce(
            key: 'push-invite-room-missing',
            e: Exception('Invite room not found after waiting for it in sync'),
            data: {'room_id': event.room.id},
          );
          return;
        }
      }
      if (SpaceCodeController.isInviteFromCode(room)) {
        Logs().v('Push message is for a class code join. Do not display.');
        return;
      }
    }
  }
  // Pangea#

  if (event.type.startsWith('m.call')) {
    // make sure bg sync is on (needed to update hold, unhold events)
    // prevent over write from app life cycle change
    client.backgroundSync = true;
  }

  if (event.type == EventTypes.CallHangup) {
    client.backgroundSync = false;
  }

  if (event.type.startsWith('m.call') && event.type != EventTypes.CallInvite) {
    Logs().v('Push message is a m.call but not invite. Do not display.');
    return;
  }

  if ((event.type.startsWith('m.call') &&
          event.type != EventTypes.CallInvite) ||
      event.type == 'org.matrix.call.sdp_stream_metadata_changed') {
    Logs().v('Push message was for a call, but not call invite.');
    return;
  }

  l10n ??= await L10n.delegate.load(PlatformDispatcher.instance.locale);
  final matrixLocals = MatrixLocals(l10n);

  // Calculate the body
  // #Pangea
  // final body = event.type == EventTypes.Encrypted
  //     ? l10n.newMessageInFluffyChat
  //     : await event.calcLocalizedBody(
  //         matrixLocals,
  //         plaintextBody: true,
  //         withSenderNamePrefix: false,
  //         hideReply: true,
  //         hideEdit: true,
  //         removeMarkdown: true,
  //       );
  final hasKnocked = isKnockAcceptedInviteForClient(
    event: event,
    client: client,
  );
  // A ring reaching a closed app is the one push a learner must be able to act
  // on immediately, and the SDK has no words for a call event -- left to it,
  // the notification that rings reads "sent a org.matrix.msc4075.rtc.notification
  // event".
  final isRing = event.type == PangeaEventTypes.callNotification;
  // The same question the banner asks. A push can land after the ring it
  // carries has ended -- a slow delivery, a phone waking from deep sleep --
  // and a notification for a call nobody is waiting on any more reads as a
  // call the learner can still take.
  if (isRing &&
      !IncomingCallNotification(
        event: event,
        myUserId: client.userID ?? '',
        // A push knows nothing about a call this process is in. The banner
        // does, and turns a busy ring down itself.
        alreadyJoined: false,
      ).shouldRing(DateTime.now())) {
    Logs().i('Push for ring ${event.eventId} that no longer rings here');
    return;
  }
  final isMissedCall = event.type == PangeaEventTypes.call;
  final body = hasKnocked
      ? l10n.knockAccepted
      : isMissedCall
      // Only a missed call's card pushes; see setPangeaPushRules.
      ? (event.content['video'] == true
            ? l10n.callHistoryMissedVideoCall
            : l10n.callHistoryMissedCall)
      : isRing
      ? (IncomingRing.videoFromContent(event.content)
            ? l10n.callIncomingVideo
            : l10n.callIncomingVoice)
      : event.type == EventTypes.Encrypted
      ? l10n.newMessageInPangeaChat
      : await event.calcLocalizedBody(
          matrixLocals,
          plaintextBody: true,
          withSenderNamePrefix: false,
          hideReply: true,
          hideEdit: true,
          removeMarkdown: true,
        );
  // Pangea#

  // The person object for the android message style notification
  final avatar = event.room.avatar;
  final senderAvatar = event.room.isDirectChat
      ? avatar
      : event.senderFromMemoryOrFallback.avatarUrl;

  Uint8List? roomAvatarFile, senderAvatarFile;
  try {
    roomAvatarFile = await client
        .downloadAvatarCached(
          avatar,
          thumbnailMethod: ThumbnailMethod.crop,
          width: notificationAvatarDimension,
          height: notificationAvatarDimension,
          animated: false,
          isThumbnail: true,
          rounded: true,
        )
        .timeout(const Duration(seconds: 3));
  } catch (e, s) {
    Logs().e('Unable to get avatar picture', e, s);
  }
  try {
    senderAvatarFile = event.room.isDirectChat
        ? roomAvatarFile
        : await client
              .downloadAvatarCached(
                senderAvatar,
                thumbnailMethod: ThumbnailMethod.crop,
                width: notificationAvatarDimension,
                height: notificationAvatarDimension,
                animated: false,
                isThumbnail: true,
                rounded: true,
              )
              .timeout(const Duration(seconds: 3));
  } catch (e, s) {
    Logs().e('Unable to get avatar picture', e, s);
  }

  final id = notification.roomId.hashCode;

  final senderName = event.senderFromMemoryOrFallback.localizedDisplayname(
    l10n,
  );
  // Show notification

  final newMessage = Message(
    body,
    event.originServerTs,
    Person(
      bot: event.messageType == MessageTypes.Notice,
      key: event.senderId,
      name: senderName,
      icon: senderAvatarFile == null
          ? null
          : ByteArrayAndroidIcon(senderAvatarFile),
    ),
  );

  final messagingStyleInformation = PlatformInfos.isAndroid
      ? await AndroidFlutterLocalNotificationsPlugin()
            .getActiveNotificationMessagingStyle(id)
      : null;
  messagingStyleInformation?.messages?.add(newMessage);

  final roomName = event.room.getLocalizedDisplayname(MatrixLocals(l10n));

  final notificationGroupId = event.room.isDirectChat
      ? 'directChats'
      : 'groupChats';
  // #Pangea
  // final groupName = event.room.isDirectChat ? l10n.directChats : l10n.groups;
  final groupName = event.room.isDirectChat ? l10n.directChats : l10n.chats;
  // Pangea#

  final messageRooms = AndroidNotificationChannelGroup(
    notificationGroupId,
    groupName,
  );
  final roomsChannel = AndroidNotificationChannel(
    event.room.id,
    roomName,
    groupId: notificationGroupId,
  );

  await flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannelGroup(messageRooms);
  await flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(roomsChannel);

  final androidPlatformChannelSpecifics = AndroidNotificationDetails(
    AppConfig.pushNotificationsChannelId,
    l10n.incomingMessages,
    number: notification.counts?.unread,
    category: AndroidNotificationCategory.message,
    shortcutId: event.room.id,
    styleInformation:
        messagingStyleInformation ??
        MessagingStyleInformation(
          Person(
            name: senderName,
            icon: roomAvatarFile == null
                ? null
                : ByteArrayAndroidIcon(roomAvatarFile),
            key: event.roomId,
            important: event.room.isFavourite,
          ),
          conversationTitle: event.room.isDirectChat ? null : roomName,
          groupConversation: !event.room.isDirectChat,
          messages: [newMessage],
        ),
    ticker: event.calcLocalizedBodyFallback(
      matrixLocals,
      plaintextBody: true,
      withSenderNamePrefix: !event.room.isDirectChat,
      hideReply: true,
      hideEdit: true,
      removeMarkdown: true,
    ),
    importance: Importance.high,
    priority: Priority.max,
    // A missed call replaces a ring that has just stopped; chiming for it as
    // well would be a second alert for the same call.
    silent: isMissedCall,
    groupKey: event.room.spaceParents.firstOrNull?.roomId ?? 'rooms',
    actions: event.type == EventTypes.RoomMember || !useNotificationActions
        ? null
        : <AndroidNotificationAction>[
            AndroidNotificationAction(
              FluffyChatNotificationActions.markAsRead.name,
              l10n.markAsRead,
              semanticAction: SemanticAction.markAsRead,
            ),
          ],
  );
  final iOSPlatformChannelSpecifics = DarwinNotificationDetails(
    attachments: PlatformInfos.isIOS
        ? await NotificationAvatarAttachment.forRoom(
            roomAvatarFile,
            roomId: event.room.id,
          )
        : null,
  );
  final platformChannelSpecifics = NotificationDetails(
    android: androidPlatformChannelSpecifics,
    iOS: iOSPlatformChannelSpecifics,
  );

  final title = event.room.getLocalizedDisplayname(MatrixLocals(l10n));

  if (PlatformInfos.isAndroid && messagingStyleInformation == null) {
    await _setShortcut(event, l10n, title, roomAvatarFile);
  }

  // #Pangea - Include activity session data in payload
  final Map<String, String> additionalDataMap = {};
  if (additionalData != null) {
    additionalData.forEach((key, value) {
      if (value is String) {
        additionalDataMap[key] = value;
      }
    });
  }
  final payload = FluffyChatPushPayload(
    client.clientName,
    event.room.id,
    event.eventId,
    additionalData: additionalDataMap,
  ).toString();
  // Pangea#

  await flutterLocalNotificationsPlugin.show(
    id,
    title,
    body,
    platformChannelSpecifics,
    // #Pangea
    // payload: FluffyChatPushPayload(
    //   client.clientName,
    //   event.room.id,
    //   event.eventId,
    // ).toString(),
    payload: payload,
    // Pangea#
  );
  Logs().v('Push helper has been completed!');
}

class FluffyChatPushPayload {
  final String? clientName, roomId, eventId;
  // #Pangea
  final Map<String, String> additionalData;
  // Pangea#

  // #Pangea
  // FluffyChatPushPayload(this.clientName, this.roomId, this.eventId);
  FluffyChatPushPayload(
    this.clientName,
    this.roomId,
    this.eventId, {
    this.additionalData = const {},
  });
  // Pangea#

  /// The [ErrorHandler.logErrorOnce] key for a payload whose additional data
  /// does not parse.
  static const String payloadAdditionalDataReportKey =
      'push-payload-additional-data';

  factory FluffyChatPushPayload.fromString(String payload) {
    final parts = payload.split('|');
    // #Pangea
    // if (parts.length != 3) {
    //   return FluffyChatPushPayload(null, null, null);
    // }
    // return FluffyChatPushPayload(parts[0], parts[1], parts[2]);
    if (parts.length < 3) {
      return FluffyChatPushPayload(null, null, null);
    }

    Map<String, String> additionalData = {};
    if (parts.length > 3) {
      try {
        // The JSON is the rest of the payload: a value inside it can contain
        // '|' (a message body), which must not truncate it.
        additionalData = Map<String, String>.from(
          jsonDecode(parts.sublist(3).join('|')),
        );
      } catch (e, s) {
        Logs().e('Unable to parse additional data from payload', e, s);
        // The app writes this JSON itself ([toString]), so a payload that
        // does not parse is a bug. The error is not sent as is: a parse
        // error quotes its input, which can hold a message body.
        ErrorHandler.logErrorOnce(
          key: payloadAdditionalDataReportKey,
          e: Exception(
            'Push payload additional data did not parse: ${e.runtimeType}',
          ),
          s: s,
          data: {'part_count': parts.length},
        );
      }
    }
    return FluffyChatPushPayload(
      parts[0],
      parts[1],
      parts[2],
      additionalData: additionalData,
    );
    // Pangea#
  }

  // #Pangea
  // @override
  // String toString() => '$clientName|$roomId|$eventId';
  @override
  String toString() =>
      '$clientName|$roomId|$eventId|${jsonEncode(additionalData)}';
  // Pangea#
}

/// Creates a shortcut for Android platform but does not block displaying the
/// notification. This is optional but provides a nicer view of the
/// notification popup.
Future<void> _setShortcut(
  Event event,
  L10n l10n,
  String title,
  Uint8List? avatarFile,
) async {
  final flutterShortcuts = FlutterShortcuts();
  await flutterShortcuts.initialize(debug: !kReleaseMode);
  await flutterShortcuts.pushShortcutItem(
    shortcut: ShortcutItem(
      id: event.room.id,
      action: AppConfig.inviteLinkPrefix + event.room.id,
      shortLabel: title,
      conversationShortcut: true,
      icon: avatarFile == null ? null : base64Encode(avatarFile),
      shortcutIconAsset: avatarFile == null
          ? ShortcutIconAsset.androidAsset
          : ShortcutIconAsset.memoryAsset,
      isImportant: event.room.isFavourite,
    ),
  );
}
