/*
 *   Famedly
 *   Copyright (C) 2020, 2021 Famedly GmbH
 *   Copyright (C) 2021 Fluffychat
 *
 *   This program is free software: you can redistribute it and/or modify
 *   it under the terms of the GNU Affero General Public License as
 *   published by the Free Software Foundation, either version 3 of the
 *   License, or (at your option) any later version.
 *
 *   This program is distributed in the hope that it will be useful,
 *   but WITHOUT ANY WARRANTY; without even the implied warranty of
 *   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 *   GNU Affero General Public License for more details.
 *
 *   You should have received a copy of the GNU Affero General Public License
 *   along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_new_badger/flutter_new_badger.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;
import 'package:unifiedpush/unifiedpush.dart';
import 'package:unifiedpush_ui/unifiedpush_ui.dart';

import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/notifications/background_push_notification.dart';
import 'package:fluffychat/features/notifications/notification_tap_utils.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/main.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/routes/chat/calls/ios_call_screen.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/local_notifications_extension.dart';
import '../config/app_config.dart';
import '../config/setting_keys.dart';
import '../widgets/matrix.dart';
import 'platform_infos.dart';

//<GOOGLE_SERVICES>import 'package:fcm_shared_isolate/fcm_shared_isolate.dart';

class NoTokenException implements Exception {
  String get cause => 'Cannot get firebase token';
}

class BackgroundPush {
  static BackgroundPush? _instance;
  final FlutterLocalNotificationsPlugin _flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();
  Client client;
  MatrixState? matrix;
  String? _fcmToken;
  void Function(String errorMsg, {Uri? link})? onFcmError;
  L10n? l10n;

  Future<void> loadLocale() async {
    final context = matrix?.context;
    // inspired by _lookupL10n in .dart_tool/flutter_gen/gen_l10n/l10n.dart
    l10n ??=
        (context != null ? L10n.of(context) : null) ??
        (await L10n.delegate.load(PlatformDispatcher.instance.locale));
  }

  final pendingTests = <String, Completer<void>>{};
  bool firebaseEnabled = false;

  //<GOOGLE_SERVICES>final firebase = FcmSharedIsolate();

  DateTime? lastReceivedPush;

  bool upAction = false;

  void _init() async {
    //<GOOGLE_SERVICES>firebaseEnabled = true;
    try {
      // #Pangea
      // Handle notifications when app is opened from terminated/background state
      FirebaseMessaging.instance.getInitialMessage().then(_onOpenNotification);
      FirebaseMessaging.onMessageOpenedApp.listen(_onOpenNotification);
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      if (PlatformInfos.isIOS) {
        // The listener registers itself with the binding and lives as long as
        // the app, like this instance.
        AppLifecycleListener(onResume: _openTappedLaunchPush);
      }
      // Pangea#
      mainIsolateReceivePort?.listen((message) async {
        try {
          await notificationTap(
            NotificationResponseJson.fromJsonString(message),
            client: client,
            router: FluffyChatApp.router,
            l10n: l10n,
          );
        } catch (e, s) {
          Logs().wtf('Main Notification Tap crashed', e, s);
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {'tap_source': 'main_isolate_port'},
          );
        }
      });
      if (PlatformInfos.isAndroid) {
        final port = ReceivePort();
        IsolateNameServer.removePortNameMapping('background_tab_port');
        IsolateNameServer.registerPortWithName(
          port.sendPort,
          'background_tab_port',
        );
        port.listen((message) async {
          try {
            await notificationTap(
              NotificationResponseJson.fromJsonString(message),
              client: client,
              router: FluffyChatApp.router,
              l10n: l10n,
            );
          } catch (e, s) {
            Logs().wtf('Main Notification Tap crashed', e, s);
            ErrorHandler.logError(
              e: e,
              s: s,
              data: {'tap_source': 'background_tab_port'},
            );
          }
        });
      }
      await _flutterLocalNotificationsPlugin.initialize(
        const InitializationSettings(
          // #Pangea
          // android: AndroidInitializationSettings('notifications_icon'),
          // iOS: DarwinInitializationSettings(),
          android: AndroidInitializationSettings('@mipmap/notification_icon'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
            requestProvisionalPermission: false,
          ),
          // Pangea#
        ),
        onDidReceiveNotificationResponse: (response) => notificationTap(
          response,
          client: client,
          router: FluffyChatApp.router,
          l10n: l10n,
        ),
        onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
      );

      // A tap that launched the app arrives only here, never through
      // onDidReceiveNotificationResponse. It is read at startup, beside
      // getInitialMessage above, because on Android every closed-app
      // notification is a local one the app drew itself (#9110), so
      // getInitialMessage finds nothing. It used to be read in setupPush,
      // which only the chat list calls, so a cold start on the map never
      // opened the tapped room (#9251).
      _flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails().then((
        details,
      ) async {
        final response = details?.notificationResponse;
        if (details?.didNotificationLaunchApp != true || response == null) {
          return;
        }
        await notificationTap(
          response,
          client: client,
          router: FluffyChatApp.router,
          l10n: l10n,
        );
      });

      // #Pangea
      // Handle notifications when app is in foreground
      // Pass additionalData to preserve activity session info for local notifications
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        pushHelper(
          PushNotification.fromJson(message.data),
          client: client,
          l10n: l10n,
          activeRoomId: matrix?.activeRoomId,
          flutterLocalNotificationsPlugin: _flutterLocalNotificationsPlugin,
          additionalData: message.data,
        );
      });
      // Pangea#

      Logs().v('Flutter Local Notifications initialized');
      //<GOOGLE_SERVICES>firebase.setListeners(
      //<GOOGLE_SERVICES>  onMessage: (message) => pushHelper(
      //<GOOGLE_SERVICES>    PushNotification.fromJson(
      //<GOOGLE_SERVICES>      Map<String, dynamic>.from(message['data'] ?? message),
      //<GOOGLE_SERVICES>    ),
      //<GOOGLE_SERVICES>    client: client,
      //<GOOGLE_SERVICES>    l10n: l10n,
      //<GOOGLE_SERVICES>    activeRoomId: matrix?.activeRoomId,
      //<GOOGLE_SERVICES>    flutterLocalNotificationsPlugin: _flutterLocalNotificationsPlugin,
      //<GOOGLE_SERVICES>  ),
      //<GOOGLE_SERVICES>  // #Pangea
      //<GOOGLE_SERVICES>  onNewToken: (token) {
      //<GOOGLE_SERVICES>     _fcmToken = token;
      //<GOOGLE_SERVICES>     debugPrint('Fcm token $_fcmToken');
      //<GOOGLE_SERVICES>     setupPush();
      //<GOOGLE_SERVICES>   },
      //<GOOGLE_SERVICES>  // Pangea#
      //<GOOGLE_SERVICES>);

      if (Platform.isAndroid) {
        await UnifiedPush.initialize(
          onNewEndpoint: _newUpEndpoint,
          onRegistrationFailed: (_, i) => _upUnregistered(i),
          onUnregistered: _upUnregistered,
          onMessage: _onUpMessage,
        );
      }
    } catch (e, s) {
      Logs().e('Unable to initialize Flutter local notifications', e, s);
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  BackgroundPush._(this.client) {
    _init();
  }

  // #Pangea
  /// A push can make iOS start a closed app in the background. The Firebase
  /// plugin then keeps that push as the launch notification, and when the
  /// person later taps it, reports the tap only through getInitialMessage,
  /// never through onMessageOpenedApp. The startup call to getInitialMessage
  /// came before the tap and found nothing, so ask again whenever the app
  /// comes to the front. The plugin answers once, and only after a tap on
  /// that push (#10175).
  void _openTappedLaunchPush() => FirebaseMessaging.instance
      .getInitialMessage()
      .then(_onOpenNotification)
      .catchError((e, s) => ErrorHandler.logError(e: e, s: s, data: {}));

  Future<void> _onOpenNotification(RemoteMessage? message) async {
    // Early return if no room_id.
    final roomId = message?.data['room_id'];
    if (roomId is! String || roomId.isEmpty) return;
    await NotificationTapUtil.handleNotificationTap(
      client: client,
      roomId: roomId,
      notification: message?.data,
      router: FluffyChatApp.router,
    );
  }
  // Pangea#

  factory BackgroundPush.clientOnly(Client client) {
    return _instance ??= BackgroundPush._(client);
  }

  factory BackgroundPush(
    MatrixState matrix, {
    final void Function(String errorMsg, {Uri? link})? onFcmError,
  }) {
    final instance = BackgroundPush.clientOnly(matrix.client);
    instance.matrix = matrix;
    // ignore: prefer_initializing_formals
    instance.onFcmError = onFcmError;
    instance._hearVoipToken();
    return instance;
  }

  /// The iOS VoIP pusher's app ID. A build run from Xcode gets its push token
  /// from Apple's sandbox, which only the `.dev` app ID sends to.
  static String get _voipAppId =>
      '${AppConfig.pushNotificationsAppId}.voip${kReleaseMode ? '' : '.dev'}';

  bool _hearingVoipToken = false;

  /// The VoIP token this phone last registered, so a replaced one can be
  /// taken back. Only this phone's: the account's other iPhones have VoIP
  /// pushers of their own under the same app ID.
  String? _voipPushkey;

  void _hearVoipToken() {
    if (_hearingVoipToken || !PlatformInfos.isIOS) return;
    _hearingVoipToken = true;
    IosCallScreen.instance.voipToken.addListener(
      () => unawaited(_onVoipToken()),
    );
    if (IosCallScreen.instance.voipToken.value != null) {
      unawaited(_onVoipToken());
    }
  }

  /// A VoIP token arrived or changed: register it, and move the ordinary
  /// pusher to the app ID that skips rings, since the call screen rings now.
  /// [setupPush] does both.
  Future<void> _onVoipToken() => setupPush();

  /// Registers this account's VoIP pusher, which wakes the app to ring on the
  /// iOS call screen (client#9411). Sygnal sends its app ID call rings and
  /// nothing else.
  ///
  /// Tagged with the account, which Sygnal copies into each push: every
  /// account on the phone shares the one VoIP token, so the push is the only
  /// thing that can say which account a call is for.
  Future<void> setupVoipPusher() async {
    if (!PlatformInfos.isIOS || !client.isLogged()) return;
    final token = IosCallScreen.instance.voipToken.value;
    final gatewayUrl = Environment.pushGatewayUrl;
    final pushers =
        await (client.getPushers().catchError((e, s) {
          Logs().w('[Push] Unable to request pushers', e);
          _reportGetPushersFailed(e, s);
          return <Pusher>[];
        })) ??
        [];
    final replaced = _voipPushkey;
    if (replaced != null && replaced != token) {
      final old = pushers.firstWhereOrNull(
        (p) => p.appId == _voipAppId && p.pushkey == replaced,
      );
      if (old != null) {
        try {
          await client.deletePusher(old);
        } catch (e, s) {
          Logs().w('[Push] Failed to remove the replaced VoIP pusher', e);
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {'reason': 'delete_replaced_voip_pusher'},
          );
        }
      }
    }
    _voipPushkey = token;
    if (token == null) return;
    final tag = {'pangea_account': client.clientName};
    final current = pushers.firstWhereOrNull(
      (p) => p.appId == _voipAppId && p.pushkey == token,
    );
    final defaultPayload =
        current?.data.additionalProperties['default_payload'];
    if (current != null &&
        current.data.url.toString() == gatewayUrl &&
        defaultPayload is Map &&
        mapEquals(Map<String, Object?>.from(defaultPayload), tag)) {
      unawaited(matrix?.askForMicrophoneOnce());
      return;
    }
    try {
      await client.postPusher(
        Pusher(
          pushkey: token,
          appId: _voipAppId,
          appDisplayName: PlatformInfos.clientName,
          deviceDisplayName: client.deviceName!,
          lang: LanguageKeys.defaultLanguage,
          // No format: Sygnal needs each push's event type to send this app
          // ID rings alone, and `event_id_only` leaves the type out.
          data: PusherData(
            url: Uri.parse(gatewayUrl),
            additionalProperties: {'default_payload': tag},
          ),
          kind: 'http',
        ),
        append: false,
      );
      // Calls can ring to this phone from here on.
      unawaited(matrix?.askForMicrophoneOnce());
    } catch (e, s) {
      Logs().e('[Push] Unable to set the VoIP pusher', e, s);
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> cancelNotification(String roomId) async {
    Logs().v('Cancel notification for room', roomId);
    await _flutterLocalNotificationsPlugin.cancel(roomId.hashCode);

    // Workaround for app icon badge not updating
    if (Platform.isIOS) {
      // #Pangea
      final enabled = await matrix?.notificationsEnabled;
      if (enabled != true) return;
      // Pangea#
      final unreadCount = client.rooms
          .where((room) => room.isUnreadOrInvited && room.id != roomId)
          .length;
      // #Pangea
      try {
        // Pangea#
        if (unreadCount == 0) {
          FlutterNewBadger.removeBadge();
        } else {
          FlutterNewBadger.setBadge(unreadCount);
        }
        // #Pangea
      } catch (e) {
        GoogleAnalytics.failUpdateNotificationBadge();
      }
      // Pangea#
      return;
    }
  }

  // #Pangea
  Future<void> cancelAllNotifications() async {
    Logs().v('Cancel all notifications');
    await _flutterLocalNotificationsPlugin.cancelAll();

    if ((!Platform.isIOS)) return;

    final enabled = await matrix?.notificationsEnabled;
    if (enabled != true) return;

    try {
      FlutterNewBadger.removeBadge();
    } catch (e) {
      GoogleAnalytics.failUpdateNotificationBadge();
    }
  }
  // Pangea#

  Future<void> setupPusher({
    String? gatewayUrl,
    String? token,
    Set<String?>? oldTokens,
    bool useDeviceSpecificAppId = false,
  }) async {
    // #Pangea
    // if (PlatformInfos.isIOS) {
    //   //<GOOGLE_SERVICES>await firebase.requestPermission();
    // }
    // if (PlatformInfos.isAndroid) {
    //   _flutterLocalNotificationsPlugin
    //       .resolvePlatformSpecificImplementation<
    //         AndroidFlutterLocalNotificationsPlugin
    //       >()
    //       ?.requestNotificationsPermission();
    // }
    // Pangea#
    final clientName = PlatformInfos.clientName;
    oldTokens ??= <String>{};
    final pushers =
        await (client.getPushers().catchError((e, s) {
          Logs().w('[Push] Unable to request pushers', e);
          _reportGetPushersFailed(e, s);
          return <Pusher>[];
        })) ??
        [];
    var setNewPusher = false;
    // Just the plain app id, we add the Android suffix later
    var appId = AppConfig.pushNotificationsAppId;
    // we need the deviceAppId to remove potential legacy UP pusher
    var deviceAppId = '$appId.${client.deviceID}';
    // appId may only be up to 64 chars as per spec
    if (deviceAppId.length > 64) {
      deviceAppId = deviceAppId.substring(0, 64);
    }
    if (!useDeviceSpecificAppId && PlatformInfos.isAndroid) {
      // Sygnal sends this app ID data-only pushes, which BackgroundPushNotification
      // turns into a notification with the avatar. Released builds register
      // '.data_message', which still gets visible notifications: flipping that
      // one would leave every build that hasn't updated with no notification at
      // all while closed. Re-registering under this ID drops the old pusher,
      // since it shares the pushkey. Calls need nothing more on Android: rings
      // arrive through this same pusher, with no change on the gateway.
      appId += '.data_only';
    }
    if (!useDeviceSpecificAppId &&
        PlatformInfos.isIOS &&
        IosCallScreen.instance.voipToken.value != null) {
      // Rings reach this phone as VoIP pushes, on the call screen, so its
      // ordinary pusher moves to the app ID Sygnal sends no rings to: each
      // ring would otherwise also arrive as a banner. Re-registering under
      // this ID drops the old pusher, since it shares the pushkey.
      appId += '.ios';
    }
    final thisAppId = useDeviceSpecificAppId ? deviceAppId : appId;
    if (gatewayUrl != null && token != null) {
      final currentPushers = pushers.where((pusher) => pusher.pushkey == token);
      if (currentPushers.length == 1 &&
          currentPushers.first.kind == 'http' &&
          currentPushers.first.appId == thisAppId &&
          currentPushers.first.appDisplayName == clientName &&
          currentPushers.first.deviceDisplayName == client.deviceName &&
          currentPushers.first.lang == 'en' &&
          // #Pangea
          currentPushers.first.lang == LanguageKeys.defaultLanguage &&
          // Pangea#
          currentPushers.first.data.url.toString() == gatewayUrl &&
          currentPushers.first.data.format ==
              // #Pangea
              // AppSettings.pushNotificationsPusherFormat.value &&
              null &&
          // Pangea#
          mapEquals(currentPushers.single.data.additionalProperties, {
            "data_message": pusherDataMessageFormat,
          })) {
        Logs().i('[Push] Pusher already set');
        // Calls can ring to this phone; on Android only if it may notify.
        unawaited(matrix?.askForCallRingingOnce());
      } else {
        Logs().i('Need to set new pusher');
        oldTokens.add(token);
        if (client.isLogged()) {
          setNewPusher = true;
        }
      }
    } else {
      Logs().w('[Push] Missing required push credentials');
    }
    for (final pusher in pushers) {
      if ((token != null &&
              pusher.pushkey != token &&
              deviceAppId == pusher.appId) ||
          oldTokens.contains(pusher.pushkey)) {
        try {
          await client.deletePusher(pusher);
          Logs().i('[Push] Removed legacy pusher for this device');
        } catch (err, s) {
          Logs().w('[Push] Failed to remove old pusher', err);
          // Runs on every push setup, so a pusher that cannot be removed would
          // otherwise report on every visit to the chat list.
          ErrorHandler.logErrorOnce(
            key: 'push-delete-old-pusher',
            e: err,
            s: s,
            data: {'reason': 'delete_old_pusher'},
          );
        }
      }
    }
    if (setNewPusher) {
      try {
        await client.postPusher(
          Pusher(
            pushkey: token!,
            appId: thisAppId,
            appDisplayName: clientName,
            deviceDisplayName: client.deviceName!,
            //#Pangea
            // lang: 'en',
            lang: LanguageKeys.defaultLanguage,
            // Pangea#
            data: PusherData(
              url: Uri.parse(gatewayUrl!),
              // #Pangea
              // format: AppSettings.pushNotificationsPusherFormat.value,
              // Pangea#
              additionalProperties: {"data_message": pusherDataMessageFormat},
            ),
            kind: 'http',
          ),
          append: false,
        );
        // Calls can ring to this phone from here on; on Android only if it
        // may notify.
        unawaited(matrix?.askForCallRingingOnce());
      } catch (e, s) {
        Logs().e('[Push] Unable to set pushers', e, s);
        // #Pangea
        ErrorHandler.logError(e: e, s: s, data: {});
        // Pangea#
      }
    }
  }

  final pusherDataMessageFormat = Platform.isAndroid
      ? 'android'
      : Platform.isIOS
      ? 'ios'
      : null;

  /// Push setup runs on every visit to the chat list, and on iOS reads the
  /// pushers twice (VoIP, then ordinary), so a failed read reports once per
  /// session.
  static void _reportGetPushersFailed(Object e, StackTrace s) =>
      ErrorHandler.logErrorOnce(
        key: 'push-get-pushers',
        e: e,
        s: s,
        data: {'reason': 'get_pushers'},
      );

  /// Mobile only. On the web an open tab rings through the in-app banner;
  /// ringing a closed browser needs web push, a later phase
  /// (voice-video-calls.instructions.md, "Ringing when the app is closed").
  Future<void> setupPush() async {
    Logs().d("SetupPush");
    if (client.onLoginStateChanged.value != LoginState.loggedIn ||
        !PlatformInfos.isMobile ||
        matrix == null) {
      return;
    }
    // Do not setup unifiedpush if this has been initialized by
    // an unifiedpush action
    if (upAction) {
      return;
    }
    // Here as well as when the token arrives: it usually arrives at launch,
    // before anyone has signed in, and this is what runs once they have.
    if (PlatformInfos.isIOS) await setupVoipPusher();
    if (!PlatformInfos.isIOS &&
        (await UnifiedPush.getDistributors()).isNotEmpty) {
      await setupUp();
    } else {
      await setupFirebase();
    }
  }

  /// Whether a failed push setup is worth telling the user about.
  ///
  /// Only when the build actually HAS Firebase compiled in: a build without
  /// the GOOGLE_SERVICES lines cannot get a token by construction, and that
  /// is a build fact, not an error -- the popup it used to raise told every
  /// user of such a build that something went wrong when nothing did.
  static bool shouldWarnNoPush({required bool firebaseEnabled}) =>
      firebaseEnabled;

  Future<void> _noFcmWarning() async {
    if (!shouldWarnNoPush(firebaseEnabled: firebaseEnabled)) {
      Logs().i('Push is not compiled into this build; no warning shown');
      return;
    }
    if (matrix == null) {
      return;
    }
    if (AppSettings.showNoGoogle.value) {
      return;
    }
    await loadLocale();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      onFcmError?.call(l10n!.oopsPushError);
    });
  }

  Future<void> setupFirebase() async {
    Logs().v('Setup firebase');
    if (_fcmToken?.isEmpty ?? true) {
      try {
        //<GOOGLE_SERVICES>_fcmToken = await firebase.getToken();
        if (_fcmToken == null) throw ('PushToken is null');
      } catch (e, s) {
        Logs().w('[Push] cannot get token', e, e is String ? null : s);
        // A build without Firebase compiled in has no token by construction
        // (see [shouldWarnNoPush]); only a build that has it is reporting a
        // failure. Warning: a device without Google services cannot get one
        // either, and nothing in code can fix that.
        if (shouldWarnNoPush(firebaseEnabled: firebaseEnabled)) {
          ErrorHandler.logErrorOnce(
            key: 'push-fcm-token',
            e: e,
            s: e is String ? null : s,
            data: {'reason': 'fcm_token_unavailable'},
            level: SentryLevel.warning,
          );
        }
        await _noFcmWarning();
        return;
      }
    }
    await setupPusher(
      // #Pangea
      // gatewayUrl: AppSettings.pushNotificationsGatewayUrl.value,
      gatewayUrl: Environment.pushGatewayUrl,
      // Pangea#
      token: _fcmToken,
    );
  }

  Future<void> setupUp() async {
    await UnifiedPushUi(
      context: matrix!.context,
      instances: ["default"],
      unifiedPushFunctions: UPFunctions(),
      showNoDistribDialog: false,
      onNoDistribDialogDismissed: () {}, // TODO: Implement me
    ).registerAppWithDialog();
  }

  Future<void> _newUpEndpoint(PushEndpoint newPushEndpoint, String i) async {
    final newEndpoint = newPushEndpoint.url;
    upAction = true;
    if (newEndpoint.isEmpty) {
      await _upUnregistered(i);
      return;
    }
    var endpoint =
        'https://matrix.gateway.unifiedpush.org/_matrix/push/v1/notify';
    try {
      final url = Uri.parse(newEndpoint)
          .replace(path: '/_matrix/push/v1/notify', query: '')
          .toString()
          .split('?')
          .first;
      final res = json.decode(
        utf8.decode((await http.get(Uri.parse(url))).bodyBytes),
      );
      if (res['gateway'] == 'matrix' ||
          (res['unifiedpush'] is Map &&
              res['unifiedpush']['gateway'] == 'matrix')) {
        endpoint = url;
      }
    } catch (e) {
      Logs().i(
        '[Push] No self-hosted unified push gateway present: $newEndpoint',
      );
    }
    Logs().i('[Push] UnifiedPush using endpoint $endpoint');
    final oldTokens = <String?>{};
    try {
      //<GOOGLE_SERVICES>final fcmToken = await firebase.getToken();
      //<GOOGLE_SERVICES>oldTokens.add(fcmToken);
    } catch (_) {}
    await setupPusher(
      gatewayUrl: endpoint,
      token: newEndpoint,
      oldTokens: oldTokens,
      useDeviceSpecificAppId: true,
    );
    await AppSettings.unifiedPushEndpoint.setItem(newEndpoint);
    await AppSettings.unifiedPushRegistered.setItem(true);
  }

  Future<void> _upUnregistered(String i) async {
    upAction = true;
    Logs().i('[Push] Removing UnifiedPush endpoint...');
    final oldEndpoint = AppSettings.unifiedPushEndpoint.value;
    await AppSettings.unifiedPushEndpoint.setItem(
      AppSettings.unifiedPushEndpoint.defaultValue,
    );
    await AppSettings.unifiedPushRegistered.setItem(false);
    if (oldEndpoint.isNotEmpty) {
      // remove the old pusher
      await setupPusher(oldTokens: {oldEndpoint});
    }
  }

  Future<void> _onUpMessage(PushMessage pushMessage, String i) async {
    Logs().wtf('Push Notification from UP received', pushMessage);
    final message = pushMessage.content;
    upAction = true;
    final data = Map<String, dynamic>.from(
      json.decode(utf8.decode(message))['notification'],
    );
    // UP may strip the devices list
    data['devices'] ??= [];
    await pushHelper(
      PushNotification.fromJson(data),
      client: client,
      l10n: l10n,
      activeRoomId: matrix?.activeRoomId,
      flutterLocalNotificationsPlugin: _flutterLocalNotificationsPlugin,
      useNotificationActions:
          false, // Buggy with UP: https://codeberg.org/UnifiedPush/flutter-connector/issues/34
    );
  }
}

class UPFunctions extends UnifiedPushFunctions {
  final List<String> features = [
    /*list of features*/
  ];

  @override
  Future<String?> getDistributor() async {
    return await UnifiedPush.getDistributor();
  }

  @override
  Future<List<String>> getDistributors() async {
    return await UnifiedPush.getDistributors(features);
  }

  @override
  Future<void> registerApp(String instance) async {
    await UnifiedPush.register(instance: instance, features: features);
  }

  @override
  Future<void> saveDistributor(String distributor) async {
    await UnifiedPush.saveDistributor(distributor);
  }
}

// #Pangea
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Required for background isolate
  WidgetsFlutterBinding.ensureInitialized();
  // Every iOS push carries content-available, so a push that arrives while
  // the app is in the background also runs this, in the app's main isolate,
  // where the instance is live. iOS already shows the notification itself and
  // decorates it in the notification service extension, so building a second
  // one here would duplicate it. The app does nothing more until the person
  // taps it: a tap arrives through onMessageOpenedApp or getInitialMessage.
  // Handling delivery as a tap recorded the notice as opened and moved the
  // app with no tap (#10175). On Android this runs in its own isolate, where
  // there is no instance, and the app draws the notification.
  if (BackgroundPush._instance != null || !PlatformInfos.isAndroid) return;
  await BackgroundPushNotification.show(message.data);
}

// Pangea#
