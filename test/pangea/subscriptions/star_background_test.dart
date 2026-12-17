import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:universal_html/controller.dart';
import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/features/subscription/widgets/star_background.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/free_trial_step_view.dart';
import 'package:fluffychat/routes/settings/settings_subscription/discount_code_page.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The on-screen keyboard shortens a page. The star art behind the page must
/// not follow it: the keyboard covers the stars, it does not squash them
/// (#10145).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pixelRatio = 3.0;
  const navigationBarHeight = 48.0;
  final art = find.byType(CachedNetworkImage);

  late Client client;

  setUpAll(() async {
    client = await getTestClient();
    // The art and the plan list are both cached on disk.
    final tempDir = Directory.systemTemp.createTempSync('star_background');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
  });

  tearDownAll(() => client.dispose());

  /// Reports a keyboard of [height] the way a phone does: it covers the
  /// navigation bar first, so a page that stops above the bar only gets shorter
  /// once the keyboard is past it.
  void setKeyboardHeight(WidgetTester tester, double height) {
    tester.view.viewInsets = FakeViewPadding(bottom: height * pixelRatio);
    tester.view.viewPadding = const FakeViewPadding(
      bottom: navigationBarHeight * pixelRatio,
    );
    tester.view.padding = FakeViewPadding(
      bottom: math.max(0, navigationBarHeight - height) * pixelRatio,
    );
  }

  Future<void> pumpOnPhone(WidgetTester tester, Widget screen) async {
    tester.view.devicePixelRatio = pixelRatio;
    tester.view.physicalSize = const Size(360, 800) * pixelRatio;
    addTearDown(tester.view.reset);
    setKeyboardHeight(tester, 0);

    final controller = FakePangeaController(client: client);
    MatrixState.pangeaController = controller;
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: controller.matrixState,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: screen,
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    // The page calls the fake server, which takes a moment to answer.
    await tester.pump(const Duration(milliseconds: 10));
  }

  /// Puts the page where the workspace shell puts it: in the safe area of an
  /// outer Scaffold, which is what gives up the keyboard's height.
  Future<void> pumpDiscountCodePage(WidgetTester tester) => pumpOnPhone(
    tester,
    const Scaffold(
      body: SafeArea(child: DiscountCodePage(closeButton: CloseButton())),
    ),
  );

  Future<void> expectKeyboardLeavesStarsAlone(WidgetTester tester) async {
    final withoutKeyboard = tester.getRect(art);

    for (final height in [20.0, navigationBarHeight, 150.0, 300.0, 150.0]) {
      setKeyboardHeight(tester, height);
      await tester.pump();
      expect(
        tester.getRect(art),
        withoutKeyboard,
        reason: 'keyboard $height high',
      );
    }
  }

  testWidgets('the keyboard on the discount code page leaves the stars alone', (
    tester,
  ) async {
    await pumpDiscountCodePage(tester);
    await expectKeyboardLeavesStarsAlone(tester);
  });

  // The page has no text field, but a teacher can reach it from the course
  // request form with the keyboard still open. It has no safe area, so it runs
  // behind the navigation bar and the keyboard shortens it by its full height.
  testWidgets('a keyboard closing on the free trial page leaves them alone', (
    tester,
  ) async {
    await pumpOnPhone(
      tester,
      FreeTrialStepView(client: client, forward: () {}),
    );
    await expectKeyboardLeavesStarsAlone(tester);
  });

  /// Runs the rest of the test as in a browser whose window is [height] high.
  _BrowserWindow useBrowserWindow({required int height}) {
    final noBrowser = WindowController.instance.window;
    final browserWindow = _BrowserWindow(innerHeight: height);
    WindowController.instance.window = browserWindow;
    addTearDown(() => WindowController.instance.window = noBrowser);
    return browserWindow;
  }

  // Chrome takes away its own bar above the keyboard first, and the keyboard a
  // moment later. If the field has lost focus by then, the web engine reports
  // no keyboard in between: it gives the app only the part of the browser's
  // window that is still in sight.
  testWidgets('a keyboard in an Android browser leaves them alone', (
    tester,
  ) async {
    final browserWindow = useBrowserWindow(height: 800);
    await pumpDiscountCodePage(tester);
    final withoutKeyboard = tester.getRect(art);

    for (final (state, windowHeight, appHeight, keyboardHeight) in [
      ('open', 800, 800.0, 300.0),
      ('closing, after the first step', 800, 564.0, 0.0),
      ('closed', 800, 800.0, 0.0),
      ('open where the browser hides its toolbar for it', 856, 800.0, 300.0),
      ('open where the window itself gets shorter', 500, 800.0, 300.0),
    ]) {
      browserWindow.innerHeight = windowHeight;
      tester.view.physicalSize = Size(360, appHeight) * pixelRatio;
      setKeyboardHeight(tester, keyboardHeight);
      await tester.pump();
      expect(tester.getRect(art), withoutKeyboard, reason: 'keyboard $state');
    }
  });

  // A finger on a button takes the field's focus as it goes down, and opens the
  // next page as it lifts. Between the two, the web engine has already measured
  // the app without the keyboard's part, but still reports the keyboard. It
  // tells the app of both at the browser's next step.
  testWidgets('a page opened before that keyboard closes has them in place', (
    tester,
  ) async {
    useBrowserWindow(height: 800);
    await pumpOnPhone(tester, const Scaffold(body: TextField()));
    setKeyboardHeight(tester, 300);
    await tester.pump();

    tester.platformDispatcher.onMetricsChanged = null;
    tester.view.physicalSize = const Size(360, 500) * pixelRatio;
    tester.platformDispatcher.onMetricsChanged =
        tester.binding.handleMetricsChanged;
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            PageRouteBuilder(
              transitionDuration: Duration.zero,
              pageBuilder: (_, _, _) =>
                  FreeTrialStepView(client: client, forward: () {}),
            ),
          ),
    );
    await tester.pump();
    final asItOpened = tester.getRect(art);

    tester.view.physicalSize = const Size(360, 800) * pixelRatio;
    setKeyboardHeight(tester, 0);
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.getRect(art), tester.getRect(find.byType(StarBackground)));
    expect(asItOpened, tester.getRect(art));
  });

  testWidgets('turning the phone fits the stars to the page again', (
    tester,
  ) async {
    await pumpDiscountCodePage(tester);
    final page = find.byType(StarBackground);
    expect(tester.getRect(art), tester.getRect(page));

    tester.view.physicalSize = const Size(800, 360) * pixelRatio;
    await tester.pump();
    expect(tester.getSize(page).width, 800);
    expect(tester.getRect(art), tester.getRect(page));
  });
}

class _BrowserWindow extends Fake implements html.Window {
  @override
  int innerHeight;

  _BrowserWindow({required this.innerHeight});
}
