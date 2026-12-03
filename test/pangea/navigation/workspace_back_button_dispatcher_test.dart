import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/workspace_back_button_dispatcher.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/panel_navigator.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import '../../utils/test_client.dart';

/// Android's Back over a page, in the order things close (the moves themselves
/// are in back_steps_test.dart).
void main() {
  const chats = '/?left=chats';
  const chat = '/?left=chats,room:!a';

  late GoRouter router;
  late ValueNotifier<bool> toolbarOpen;
  late List<MethodCall> platformCalls;

  setUp(() {
    toolbarOpen = ValueNotifier(false);
    platformCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call);
          return null;
        });
  });
  tearDown(() => toolbarOpen.dispose());

  /// The app at the map, with a panel that has a toolbar of its own.
  Future<void> pumpApp(WidgetTester tester, {List<Client>? lockedFor}) async {
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => PanelNavigator(
            key: GlobalKey(),
            builder: (_) => ValueListenableBuilder(
              valueListenable: toolbarOpen,
              builder: (_, open, _) => PopScope(
                canPop: !open,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) toolbarOpen.value = false;
                },
                child: const Scaffold(),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    final dispatcher = WorkspaceBackButtonDispatcher(router);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routeInformationProvider: router.routeInformationProvider,
        routeInformationParser: router.routeInformationParser,
        routerDelegate: router.routerDelegate,
        backButtonDispatcher: dispatcher,
        onNavigationNotification: dispatcher.onNavigationNotification,
        builder: lockedFor == null
            ? null
            : (_, child) => Overlay.wrap(
                child: AppLockWidget(
                  pincode: '1234',
                  clients: lockedFor,
                  child: child!,
                ),
              ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    router.go(location);
    await tester.pumpAndSettle();
  }

  /// Presses Back. False means Android leaves the app.
  Future<bool> pressBack(WidgetTester tester) async {
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    return handled;
  }

  String location() => router.state.uri.toString();

  testWidgets('undoes the learner\'s moves, then leaves the app', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, chats);
    await go(tester, chat);

    expect(await pressBack(tester), isTrue);
    expect(location(), chats);
    expect(await pressBack(tester), isTrue);
    expect(location(), '/');
    expect(await pressBack(tester), isFalse);
  });

  testWidgets('closes a panel\'s toolbar before it undoes a move', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, chats);
    toolbarOpen.value = true;
    await tester.pumpAndSettle();

    expect(await pressBack(tester), isTrue);
    expect(toolbarOpen.value, isFalse);
    expect(location(), chats);

    expect(await pressBack(tester), isTrue);
    expect(location(), '/');
  });

  testWidgets('closes a card over the page before it undoes a move', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, chats);
    OverlayUtil.showOverlay(
      context: tester.element(find.byType(Scaffold)),
      child: const Text('card'),
      displayDetails: const CenteredOverlayDisplayDetails(
        overlayKey: 'card',
        rootOverlay: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('card'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    expect(find.text('card'), findsNothing);
    expect(location(), chats);

    expect(await pressBack(tester), isTrue);
    expect(location(), '/');
  });

  testWidgets('does not return to a location the app replaced', (tester) async {
    await pumpApp(tester);
    await go(tester, chats);
    await go(tester, '/?left=room:!course');
    router.replace('/?c=!course&left=course');
    await tester.pumpAndSettle();

    expect(await pressBack(tester), isTrue);
    expect(location(), chats);
  });

  testWidgets('leaves the app from the lock screen, not the page behind it', (
    tester,
  ) async {
    final client = await tester.runAsync(
      () => prepareTestClient(loggedIn: true),
    );
    await pumpApp(tester, lockedFor: [client!]);
    await go(tester, chats);

    await pressBack(tester);

    expect(
      platformCalls.map((call) => call.method),
      contains('SystemNavigator.pop'),
    );
    expect(location(), chats);
  });

  testWidgets('tells Android when it will act on Back', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    bool claimsBack() =>
        platformCalls
            .lastWhereOrNull(
              (call) =>
                  call.method == 'SystemNavigator.setFrameworkHandlesBack',
            )
            ?.arguments ==
        true;

    await pumpApp(tester);
    expect(claimsBack(), isFalse);
    await go(tester, chats);
    expect(claimsBack(), isTrue);

    // Android brings the app back in a new window.
    platformCalls.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(claimsBack(), isTrue);

    await pressBack(tester);
    expect(claimsBack(), isFalse);

    debugDefaultTargetPlatformOverride = null;
  });
}
