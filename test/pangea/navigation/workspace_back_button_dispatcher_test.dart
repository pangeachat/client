import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' show Client;

import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_back_button_dispatcher.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/world/panel_navigator.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../../utils/test_client.dart';

class _PangeaController extends Fake implements PangeaController {
  @override
  final MatrixState matrixState = _MatrixState();
}

class _MatrixState extends Fake implements MatrixState {
  @override
  final ValueNotifier<CallSession?> activeCall = ValueNotifier(null);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => '';
}

class _FullScreenCall extends Fake implements CallSession {
  @override
  bool fullscreen = true;

  @override
  void minimize() => fullscreen = false;
}

/// Android's Back over a page, in the order things close (the moves themselves
/// are in back_steps_test.dart).
void main() {
  const chats = '/?left=chats';
  const chat = '/?left=chats,room:!a';

  late GoRouter router;
  late ValueNotifier<bool> toolbarOpen;
  late List<MethodCall> platformCalls;

  setUp(() {
    MatrixState.pangeaController = _PangeaController();
    BackSteps.instance.clear();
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
          builder: (_, state) {
            final open = parseOpenPanels(state.uri);
            BackSteps.instance.show(state.uri, [...open.left, ...open.right]);
            return PanelNavigator(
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
            );
          },
        ),
        GoRoute(path: '/home', builder: (_, _) => const Scaffold()),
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

  Future<void> showOverlay(
    WidgetTester tester, {
    bool ignorePointer = false,
    bool blockPointerThrough = false,
  }) async {
    OverlayUtil.showOverlay(
      context: tester.element(find.byType(Scaffold)),
      child: const Text('overlay'),
      displayDetails: TransformOverlayDisplayDetails(
        overlayKey: 'overlay',
        transformTargetId: '',
        rootOverlay: true,
        ignorePointer: ignorePointer,
        blockPointerThrough: blockPointerThrough,
      ),
    );
    addTearDown(MatrixState.pAnyState.closeAllOverlays);
    await tester.pumpAndSettle();
  }

  final overlay = find.text('overlay', skipOffstage: false);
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

  testWidgets('closes a card before it undoes a move', (tester) async {
    await pumpApp(tester);
    await go(tester, chats);
    await showOverlay(tester);
    expect(overlay, findsOneWidget);

    await pressBack(tester);
    expect(overlay, findsNothing);
    expect(location(), chats);
  });

  testWidgets('closes a card that lets taps past it, like a correction', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, chats);
    await showOverlay(tester, ignorePointer: true, blockPointerThrough: true);

    await pressBack(tester);
    expect(overlay, findsNothing);
    expect(location(), chats);
  });

  testWidgets('does not wait for an animation', (tester) async {
    await pumpApp(tester);
    await go(tester, chats);
    await showOverlay(tester, ignorePointer: true);

    await pressBack(tester);
    expect(location(), '/');
  });

  testWidgets('makes a full-screen call small first', (tester) async {
    await pumpApp(tester);
    await go(tester, chats);
    final call = _FullScreenCall();
    MatrixState.pangeaController.matrixState.activeCall.value = call;

    expect(await pressBack(tester), isTrue);
    expect(call.fullscreen, isFalse);
    expect(location(), chats);

    await pressBack(tester);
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

  testWidgets('does not return to the workspace from a sign-in page', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, chats);
    await go(tester, '/home');
    expect(await pressBack(tester), isFalse);

    await go(tester, '/');
    expect(await pressBack(tester), isFalse);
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

  testWidgets('asks Android for Back in every new window', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    bool claimsBack() => platformCalls.any(
      (call) =>
          call.method == 'SystemNavigator.setFrameworkHandlesBack' &&
          call.arguments == true,
    );

    await pumpApp(tester);
    expect(claimsBack(), isTrue);

    platformCalls.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(claimsBack(), isTrue);

    debugDefaultTargetPlatformOverride = null;
  });
}
