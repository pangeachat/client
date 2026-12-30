import 'package:flutter/material.dart';

import 'package:country_picker/country_picker.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/connection_status/widgets/connection_banner.dart';
import 'package:fluffychat/features/languages/fallback_country_localizations_delegate.dart';
import 'package:fluffychat/features/languages/fallback_cupertino_localizations_delegate.dart';
import 'package:fluffychat/features/languages/fallback_material_localizations_delegate.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/navigation/legacy_redirects.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/support/report/report_hold_audience.dart';
import 'package:fluffychat/features/support/report/report_hold_detector.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/pangea/common/widgets/environment_banner.dart';
import 'package:fluffychat/routes/chat/calls/global_call_tile.dart';
import 'package:fluffychat/routes/chat/calls/incoming_call_banner.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/open_in_app_bar_inset/open_in_app_bar_inset.dart';
import 'package:fluffychat/widgets/sideways_phone_cover.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import '../utils/custom_scroll_behaviour.dart';
import 'matrix.dart';

class FluffyChatApp extends StatelessWidget {
  final Widget? testWidget;
  final List<Client> clients;
  final String? pincode;
  final SharedPreferences store;

  const FluffyChatApp({
    super.key,
    this.testWidget,
    required this.clients,
    required this.store,
    this.pincode,
  });

  static const List<LocalizationsDelegate<Object?>> localizationsDelegates = [
    L10n.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    CountryLocalizations.delegate,
    FallbackMaterialLocalizationsDelegate(),
    FallbackCupertinoLocalizationsDelegate(),
    FallbackCountryLocalizationsDelegate(),
  ];

  // Router must be outside of build method so that hot reload does not reset
  // the current path.
  static final GoRouter router = GoRouter(
    routes: AppRoutes.routes,
    onException: AppRoutes.onException,
    // #Pangea
    // Null-aware element: the analytics observer is absent when Firebase init
    // was skipped (no env config, e.g. local dev).
    // OpenDialogs: lets a prompt that arrives on its own wait for an open
    // dialog instead of covering it.
    observers: [
      ?GoogleAnalytics.getAnalyticsObserver(),
      OpenDialogs.instance.observer(),
    ],
    redirect: (context, state) {
      // Fold external links first (the redirect re-run handles panels).
      // Otherwise keep open `?right=`/`?left=`
      // panels across a left-side navigation so they aren't dropped by a bare
      // context.go — the panels are the URL's, persistent across nav.
      final legacy = LegacyRedirects.handle(state.uri);
      if (legacy != null) return legacy;
      return WorkspaceNav.preserveOpenPanels(state.uri);
    },
    // Pangea#
    debugLogDiagnostics: true,
  );

  /// Signed out there is no support chat to send a report to.
  static bool _canHoldToReport(List<Client> clients) =>
      MatrixState.isPangeaControllerInitialized &&
      clients.any((client) => client.canReportToSupport) &&
      ReportHoldAudience.current.includesThisUser;

  @override
  Widget build(BuildContext context) {
    return ThemeBuilder(
      builder: (context, themeMode, primaryColor) => MaterialApp.router(
        title: AppSettings.applicationName.value,
        themeMode: themeMode,
        theme: FluffyThemes.buildTheme(context, Brightness.light, primaryColor),
        darkTheme: FluffyThemes.buildTheme(
          context,
          Brightness.dark,
          primaryColor,
        ),
        scrollBehavior: CustomScrollBehavior(),
        // #Pangea
        locale: Provider.of<LocaleProvider>(context).locale,
        // localizationsDelegates: L10n.localizationsDelegates,
        localizationsDelegates: localizationsDelegates,
        // Pangea#
        supportedLocales: L10n.supportedLocales,
        routerConfig: router,
        // #Pangea
        // builder: (context, child) => AppLockWidget(
        builder: (context, child) => Directionality(
          textDirection: TextDirection.ltr,
          child: OpenInAppBarInset(
            child: SidewaysPhoneCover(
              child: EnvironmentBanner(
                child: AppLockWidget(
                  pincode: pincode,
                  clients: clients,
                  // Need a navigator above the Matrix widget for
                  // displaying dialogs
                  child: Matrix(
                    clients: clients,
                    store: store,
                    // Around everything the user sees, and under the app lock,
                    // so a locked app starts no report.
                    child: ReportHoldDetector(
                      router: router,
                      isEnabled: () => _canHoldToReport(clients),
                      // Inside Matrix, so the call service is resolvable; above
                      // the router, so a call announces itself wherever the
                      // learner is rather than only on the chat it belongs to.
                      child: IncomingCallBanner(
                        child: GlobalCallTile(
                          child: ConnectionBanner(
                            router: router,
                            child: testWidget ?? child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Pangea#
      ),
    );
  }
}
