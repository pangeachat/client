import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/routes/handoff/dashboard_handoff_page.dart';
import 'package:fluffychat/routes/home/login/login.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';
import 'package:fluffychat/routes/home/signup/signup.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page.dart';
import 'package:fluffychat/routes/registration/create_pangea_account_page.dart';
import 'package:fluffychat/widgets/config_viewer.dart';
import 'package:fluffychat/widgets/layouts/empty_page.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/log_view.dart';

abstract class AppRoutes {
  /// Recover through the normal world route so its shell and auth guard run.
  /// An error-page builder would bypass both and leave the invalid URL active.
  static void onException(
    BuildContext context,
    GoRouterState state,
    GoRouter router,
  ) => router.go(PRoutes.world);

  static FutureOr<String?> loggedInRedirect(
    BuildContext context,
    GoRouterState state,
  ) => PAuthGaurd.homeRedirect(context, state);

  static FutureOr<String?> loggedOutRedirect(
    BuildContext context,
    GoRouterState state,
  ) => PAuthGaurd.roomsRedirect(context, state);

  AppRoutes();

  static final List<RouteBase> routes = [
    GoRoute(
      path: '/home',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const LoginOrSignupView()),
      redirect: loggedInRedirect,
      routes: [
        GoRoute(
          path: 'login',
          pageBuilder: (context, state) =>
              defaultPageBuilder(context, state, const Login()),
          redirect: loggedInRedirect,
          // #Pangea
          routes: [
            GoRoute(
              path: 'email',
              pageBuilder: (context, state) => defaultPageBuilder(
                context,
                state,
                const Login(withEmail: true),
              ),
            ),
          ],
          // Pangea#
        ),
        // #Pangea
        GoRoute(
          path: 'signup',
          pageBuilder: (context, state) =>
              defaultPageBuilder(context, state, const SignupPage()),
          routes: [
            GoRoute(
              path: 'email',
              pageBuilder: (context, state) => defaultPageBuilder(
                context,
                state,
                const SignupPage(withEmail: true),
              ),
            ),
          ],
        ),
        // Pangea#
      ],
    ),
    GoRoute(
      path: '/logs',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const LogViewer()),
    ),
    GoRoute(
      path: '/configs',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const ConfigViewer()),
    ),
    // #Pangea
    GoRoute(
      path: '/onboarding',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const Onboarding()),
      redirect: PAuthGaurd.onboardingRedirect,
    ),
    GoRoute(
      path: '/registration',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const CreatePangeaAccountPage()),
      redirect: PAuthGaurd.registrationRedirect,
    ),
    // world_v2: the inbound course join link is the bare short code
    // `app.pangea.chat/<code>` (served by the SPA on web and delivered as a
    // path by native app links); it is NOT a render route. `LegacyRedirects`
    // folds `/<code>` into the `left=addcourse:private/<code>` token before
    // anything renders, so the join-with-code page performs the join. Logged
    // out, the folded location is cached across the login bounce like any
    // workspace URL (PAuthGaurd.roomsRedirect).
    //
    // The DM invite link (`/invite_user/<id>`, the "Share invite link" URL)
    // resolves through its own route, but that route never renders: its
    // redirect caches the invited user in its own ferry entry and lands on
    // the world map with the chat list open (or bounces to login), and the
    // shell opens the DM from there — DmInviteFerryConsumer (#8436).
    // The teacher dashboard's sign-in request (admin-dash#235): answered
    // whether or not this browser is signed in, so it has no auth guard.
    GoRoute(
      path: '/handoff/dashboard',
      pageBuilder: (context, state) =>
          defaultPageBuilder(context, state, const DashboardHandoffPage()),
    ),
    GoRoute(
      path: '${PRoutes.dmInvite}/:userID',
      redirect: PAuthGaurd.dmInviteRedirect,
    ),
    // Pangea#
    ShellRoute(
      // The shell's own navigator: a dialog or sheet opened inside it is
      // tracked too (OpenDialogs).
      observers: [OpenDialogs.instance.observer()],
      // Never use a transition on the shell route. Changing the PageBuilder
      // here based on a MediaQuery causes the child to briefly be rendered
      // twice with the same GlobalKey, blowing up the rendering.
      pageBuilder: (context, state, child) => noTransitionPageBuilder(
        context,
        state,
        WorkspaceShell(state: state, sideView: child),
      ),
      routes: [
        // #Pangea
        // World home (world_v2): the app opens onto the map, in both column and narrow mode.
        GoRoute(
          path: '/',
          redirect: loggedOutRedirect,
          pageBuilder: (context, state) =>
              defaultPageBuilder(context, state, const EmptyPage()),
        ),
      ],
    ),
  ];

  static Page noTransitionPageBuilder(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) => NoTransitionPage(
    key: state.pageKey,
    name: analyticsPageName(state),
    restorationId: state.pageKey.value,
    child: child,
  );

  static String analyticsPageName(GoRouterState state) {
    final fullPath = state.fullPath;
    if (fullPath != null && fullPath.isNotEmpty) {
      return fullPath;
    }

    final routePath = state.path;
    if (routePath != null && routePath.isNotEmpty) {
      return routePath;
    }

    if (state.uri.path.isNotEmpty) {
      return state.uri.path;
    }

    return '/';
  }

  static Page defaultPageBuilder(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) => noTransitionPageBuilder(context, state, child);
}
