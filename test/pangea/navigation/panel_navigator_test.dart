import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/routes/world/panel_navigator.dart';

/// Android's Back key inside a panel. The router offers the key to its own
/// navigators only, so a panel's nested one has to be handed it: without that,
/// Back left the app with a message's toolbar open.
void main() {
  /// [page] in a panel, drawn by the shell route as the app's panels are.
  Future<void> pumpPanel(WidgetTester tester, Widget page) async {
    final navigatorKey = GlobalKey();
    final router = GoRouter(
      routes: [
        ShellRoute(
          pageBuilder: (context, state, child) =>
              AppRoutes.noTransitionPageBuilder(
                context,
                state,
                Stack(
                  children: [
                    Offstage(child: child),
                    Positioned.fill(
                      child: PanelNavigator(
                        navigatorKey: navigatorKey,
                        builder: (_) => page,
                      ),
                    ),
                  ],
                ),
              ),
          routes: [
            GoRoute(
              path: '/',
              pageBuilder: (context, state) => AppRoutes.defaultPageBuilder(
                context,
                state,
                const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  /// Presses Back. False means nothing in the app took it, and Android leaves
  /// the app.
  Future<bool> pressBack(WidgetTester tester) async {
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    return handled;
  }

  testWidgets('Back goes to a page that has something to close', (
    tester,
  ) async {
    final toolbarOpen = ValueNotifier(false);
    addTearDown(toolbarOpen.dispose);
    await pumpPanel(
      tester,
      ValueListenableBuilder(
        valueListenable: toolbarOpen,
        // What ChatView does with its selected message.
        builder: (_, open, _) => PopScope(
          canPop: !open,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) toolbarOpen.value = false;
          },
          child: Text(open ? 'toolbar' : 'chat'),
        ),
      ),
    );

    toolbarOpen.value = true;
    await tester.pumpAndSettle();
    expect(find.text('toolbar'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    expect(find.text('chat'), findsOneWidget);

    // Nothing left to close: Back is the app's again.
    expect(await pressBack(tester), isFalse);
  });

  testWidgets('Back closes a dialog opened inside the panel', (tester) async {
    await pumpPanel(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            useRootNavigator: false,
            builder: (_) => const Text('dialog'),
          ),
          child: const Text('chat'),
        ),
      ),
    );
    await tester.tap(find.text('chat'));
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    expect(find.text('dialog'), findsNothing);
    expect(find.text('chat'), findsOneWidget);
  });
}
