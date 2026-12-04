import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/routes/world/panel_card.dart';
import 'package:fluffychat/routes/world/panel_navigator.dart';

/// Android's Back key inside a panel. The router offers the key to its own
/// navigators only, so a panel's nested one has to be handed it: without that,
/// Back left the app with a message's toolbar open.
void main() {
  late ValueNotifier<bool> toolbarOpen;
  late ValueNotifier<bool> inCard;

  setUp(() {
    toolbarOpen = ValueNotifier(false);
    inCard = ValueNotifier(false);
  });

  tearDown(() {
    toolbarOpen.dispose();
    inCard.dispose();
  });

  /// [page] in a panel, drawn by the shell route as the app's panels are: bare
  /// on a phone, in a card beside another panel.
  Future<void> pumpPanel(WidgetTester tester, Widget page) async {
    final panelKey = GlobalKey();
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
                      child: ValueListenableBuilder(
                        valueListenable: inCard,
                        builder: (_, inCard, _) {
                          final panel = PanelNavigator(
                            key: panelKey,
                            builder: (_) => page,
                          );
                          return inCard ? PanelCard(child: panel) : panel;
                        },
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

  /// A chat that closes its toolbar on Back, as ChatView does.
  Widget chat() => ValueListenableBuilder(
    valueListenable: toolbarOpen,
    builder: (_, open, _) => PopScope(
      canPop: !open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) toolbarOpen.value = false;
      },
      child: Text(open ? 'toolbar' : 'chat'),
    ),
  );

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
    await pumpPanel(tester, chat());
    toolbarOpen.value = true;
    await tester.pumpAndSettle();
    expect(find.text('toolbar'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    expect(find.text('chat'), findsOneWidget);

    // Nothing left to close: Back is the app's again.
    expect(await pressBack(tester), isFalse);
  });

  testWidgets('Back still goes to the page after the layout changes', (
    tester,
  ) async {
    await pumpPanel(tester, chat());
    toolbarOpen.value = true;
    await tester.pumpAndSettle();

    inCard.value = true;
    await tester.pumpAndSettle();
    expect(find.text('toolbar'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    expect(find.text('chat'), findsOneWidget);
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
    // A prompt waits for a dialog in a panel too.
    expect(OpenDialogs.instance.any, isTrue);

    expect(await pressBack(tester), isTrue);
    expect(find.text('dialog'), findsNothing);
    expect(find.text('chat'), findsOneWidget);
    expect(OpenDialogs.instance.any, isFalse);
  });
}
