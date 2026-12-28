import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_rating_store.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/features/authentication/server_sign_out_report.dart';
import 'package:fluffychat/features/connection_status/network_help_repo.dart';
import 'package:fluffychat/features/languages/intl_locale_data_fallback.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/navigation/workspace_screen_tracker.dart';
import 'package:fluffychat/features/notifications/nse_session.dart';
import 'package:fluffychat/features/shared_signin/shared_signin_web.dart';
import 'package:fluffychat/pangea/common/config/env_loader.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/routes/startup/device_storage_failure_app.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'config/setting_keys.dart';
import 'utils/background_push.dart';
import 'widgets/fluffy_chat_app.dart';

import 'package:fluffychat/pangea/common/utils/show_menu_long_press_bridge_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/pangea/common/utils/show_menu_long_press_bridge_web.dart';

ReceivePort? mainIsolateReceivePort;

void main() => ErrorHandler.runGuarded(_main);

Future<void> _main() async {
  // Our background push shared isolate accesses flutter-internal things very early in the startup proccess
  // To make sure that the parts of flutter needed are started up already, we need to ensure that the
  // widget bindings are initialized already.
  WidgetsFlutterBinding.ensureInitialized();

  // #Pangea
  // Path URLs, not hash URLs. The router must read the real path at boot:
  // the inbound contracts (`/<code>` join links, `/<uuid>` activity links —
  // routing.instructions.md) arrive as paths, and under the default hash
  // strategy the initial route is always `/`, leaving external links to a
  // post-frame app_links replay that RACES the logged-out login bounce
  // (joining-courses.instructions.md). CloudFront serves the SPA shell for
  // every path (the SPA index fallback), so a direct path load always boots.
  // No-op off web.
  usePathUrlStrategy();

  // The teacher dashboard's request for this app's sign-in (admin-dash#235),
  // read before the router rewrites the address. No-op off web.
  SharedSignIn.readRequest();

  // #Pangea
  try {
    await EnvLoader.load();
  } catch (e) {
    Logs().e('Failed to load .env file', e);
  }
  // The environment switcher's choice decides Sentry's environment and
  // analytics below, so it must be loaded before they start.
  await Environment.appConfigurationStorage.initStorage;

  // Force the accessibility semantics tree on when ENABLE_SEMANTICS=true, so
  // automation / assistive tech can drive the canvas-rendered UI by role+name
  // instead of screenshots. Off by default (semantics has a perf cost). The
  // handle is intentionally never disposed, keeping semantics on for the app's
  // lifetime. See playwright-testing.instructions.md.
  if (Environment.enableSemantics) {
    WidgetsBinding.instance.ensureSemantics();
  }

  if (PlatformInfos.isWeb) ShowMenuLongPressBridge.install();

  await PAuthGaurd.stashInvitationAtStart();

  await Future.wait([
    ErrorHandler.initialize(),
    PLanguageStore.initialize(),
    GoogleAnalytics.initialize(),
    IntlLocaleDataFallback.register(),
  ]);

  ///
  /// PangeaLanguage must be initialized before the runApp
  /// Then where ever you need language functions simply call PangeaLanguage pangeaLanguage = PangeaLanguage()
  /// pangeaLanguage.getList or whatever function you need
  ///
  final List<Future> initFutures = [
    GetStorage.init(),
    GetStorage.init("subscription_storage"),
    GetStorage.init('class_storage'),
    GetStorage.init('user_invite_storage'),
    GetStorage.init(ActivityRatingStore.storageKey),
  ];
  await Future.wait(initFutures);
  // Pangea#

  if (PlatformInfos.isAndroid) {
    final port = mainIsolateReceivePort = ReceivePort();
    IsolateNameServer.removePortNameMapping(AppConfig.mainIsolatePortName);
    IsolateNameServer.registerPortWithName(
      port.sendPort,
      AppConfig.mainIsolatePortName,
    );
    await waitForPushIsolateDone();
  }

  final store = await AppSettings.init();
  unawaited(NetworkHelpRepo.initialize());
  Logs().i('Welcome to ${AppSettings.applicationName.value} <3');

  // #Pangea
  // await vod.init(wasmPath: './assets/assets/vodozemac/');
  // Pangea#

  Logs().nativeColors = !PlatformInfos.isIOS;
  final clients = await _getClientsOnceStorageWorks(store);
  // Shared sign-out with the teacher dashboard (admin-dash#235): sessions that
  // began before this browser's latest sign-out are marked now, before
  // anything shows, so the first screen is the sign-in. No-op off web.
  SharedSignIn.checkAtStart(clients);

  // If the app starts in detached mode, we assume that it is in
  // background fetch mode for processing push notifications. This is
  // currently only supported on Android.
  if (PlatformInfos.isAndroid &&
      AppLifecycleState.detached == WidgetsBinding.instance.lifecycleState) {
    // Do not send online presences when app is in background fetch mode.
    for (final client in clients) {
      client.backgroundSync = false;
      client.syncPresence = PresenceType.offline;
    }

    // In the background fetch mode we do not want to waste ressources with
    // starting the Flutter engine but process incoming push notifications.
    BackgroundPush.clientOnly(clients.first);
    // To start the flutter engine afterwards we add an custom observer.
    WidgetsBinding.instance.addObserver(AppStarter(clients, store));
    Logs().i(
      '${AppSettings.applicationName.value} started in background-fetch mode. No GUI will be created unless the app is no longer detached.',
    );
    return;
  }

  // Started in foreground mode.
  Logs().i(
    '${AppSettings.applicationName.value} started in foreground mode. Rendering GUI...',
  );
  await startGui(clients, store);
}

/// The stored accounts' clients. While the device's storage stops them
/// starting, [DeviceStorageFailureApp] shows until a retry starts them, in
/// place of a signed-out client (session-lifetime.instructions.md).
Future<List<Client>> _getClientsOnceStorageWorks(
  SharedPreferences store,
) async {
  try {
    return await ClientManager.getClients(store: store);
  } on DeviceStorageException catch (failure) {
    final started = Completer<List<Client>>();
    runApp(
      DeviceStorageFailureApp(
        failure: failure,
        retry: (lastFailure) async => started.complete(
          await ClientManager.getClients(
            store: store,
            restoreFromBackup: lastFailure.clientNamesToRestore,
          ),
        ),
      ),
    );
    return started.future;
  }
}

/// Fetch the pincode for the applock and start the flutter engine.
Future<void> startGui(List<Client> clients, SharedPreferences store) async {
  // Fetch the pin for the applock if existing for mobile applications.
  String? pin;
  if (PlatformInfos.isMobile) {
    try {
      pin = await const FlutterSecureStorage().read(
        key: 'chat.fluffy.app_lock',
      );
    } catch (e, s) {
      Logs().d('Unable to read PIN from Secure storage', e, s);
    }
  }

  // Preload first client
  final firstClient = clients.firstOrNull;

  // #Pangea
  // Stamp the GA user id as early as possible — before the rooms/account-data
  // sync awaits below, which can be slow on a cold start. Otherwise
  // early-session events (session_start, first screen views) fire with only
  // the pseudonymous device id, which GA4 surfaces as a bare number (#7789).
  // userID is restored from local storage by getClients(), so it is already
  // known here. The post-sync call further down re-affirms it and clears it if
  // the staging/prod mismatch check logs the client out.
  await GoogleAnalytics.analyticsUserUpdate(
    clients.firstWhereOrNull((c) => c.isLogged())?.userID,
  );
  // Pangea#

  await firstClient?.roomsLoading;
  await firstClient?.accountDataLoading;

  // #Pangea
  // errors seems to happen a lot when users switch better production / staging
  // while testing by accident. If the account is a production account but server is
  // staging or vice versa, logout.
  if (firstClient?.userID?.domain != null) {
    final isStagingUser = firstClient!.userID!.domain!.contains("staging");
    final isStagingServer = Environment.synapseURL.contains("staging");
    if (isStagingServer != isStagingUser) {
      firstClient.markSignOutChosen();
      await firstClient.logout();
    }
  }
  final loggedInClient = clients.firstWhereOrNull((c) => c.isLogged());
  await GoogleAnalytics.analyticsUserUpdate(loggedInClient?.userID);
  // A session ended during startup went unseen by MatrixState, which clears
  // this on every later sign-out.
  if (loggedInClient == null) await NseSession.clear();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp, // Lock to portrait mode
  ]);
  // Pangea#

  // #Pangea
  // Emit a GA4 screen view on every real workspace screen change (token-derived,
  // deduped) — the observer only sees top-level page routes. See
  // google-analytics.instructions.md.
  WorkspaceScreenTracker.attach(FluffyChatApp.router);
  // runApp(FluffyChatApp(clients: clients, pincode: pin, store: store));
  runApp(
    ChangeNotifierProvider(
      create: (_) => LocaleProvider(),
      child: FluffyChatApp(clients: clients, pincode: pin, store: store),
    ),
  );
  // Pangea#
}

/// Watches the lifecycle changes to start the application when it
/// is no longer detached.
class AppStarter with WidgetsBindingObserver {
  final List<Client> clients;
  final SharedPreferences store;
  bool guiStarted = false;

  AppStarter(this.clients, this.store);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (guiStarted) return;
    if (state == AppLifecycleState.detached) return;

    Logs().i(
      '${AppSettings.applicationName.value} switches from the detached background-fetch mode to ${state.name} mode. Rendering GUI...',
    );
    // Switching to foreground mode needs to reenable send online sync presence.
    for (final client in clients) {
      client.backgroundSync = true;
      client.syncPresence = PresenceType.online;
    }
    startGui(clients, store);
    // We must make sure that the GUI is only started once.
    guiStarted = true;
  }
}
