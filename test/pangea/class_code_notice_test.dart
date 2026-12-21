import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/class_code_notice.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';

/// #9277: a signed-out visitor who opened a class link is told the code was
/// kept (signup-and-login.instructions.md § Arriving with a class code) — a
/// card on the landing, above Get started, and on the signup and login pages —
/// and nothing here uses the code up. #10105: the landing shows that card in
/// place of the "Join with your code" dialog, which read as one more step. #9527: an activity session's link
/// carries the same kind of code, and the code can't be looked up before
/// sign-in, so neither says the code is a course's.
void main() {
  const code = 'k7m2qa9';

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('class_code_notice');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
  });

  tearDown(SpaceCodeRepo.clearDestination);

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: home,
  );

  testWidgets('the notice names the saved code', (tester) async {
    await tester.pumpWidget(
      app(const Scaffold(body: ClassCodeNotice(code: code))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Code $code saved'), findsOneWidget);
    expect(
      find.textContaining(RegExp('course', caseSensitive: false)),
      findsNothing,
    );
  });

  group('the landing screen', () {
    Future<void> pumpLanding(WidgetTester tester) async {
      await tester.pumpWidget(app(const LoginOrSignupView()));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }

    // The carousel autoplays on a timer, so tear the screen down before the
    // test ends rather than leave the timer pending.
    Future<void> unmount(WidgetTester tester) =>
        tester.pumpWidget(const SizedBox());

    testWidgets('shows the saved-code card and no dialog when a class link '
        'is pending, and keeps the code', (tester) async {
      await tester.runAsync(
        () => SpaceCodeRepo.setDestination(PRoutes.joinWithCode(code)),
      );
      await pumpLanding(tester);
      expect(find.byType(ClassCodeNotice), findsOneWidget);
      expect(find.text('Code $code saved'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Join with your code'), findsNothing);
      expect(SpaceCodeRepo.pendingJoinCode, code);
      await unmount(tester);
    });

    // Slide 1 has no headline to name its image, which axe reported as an
    // unnamed role="img" (role-img-alt) on the landing page. The image itself
    // never loads in a widget test, so the e2e axe audit checks the role.
    testWidgets('names slide 1 by the brand line its image draws', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpLanding(tester);
      expect(
        find.bySemanticsLabel('Learn a language while texting your friends!'),
        findsOneWidget,
      );
      await unmount(tester);
      semantics.dispose();
    });

    testWidgets('shows no card when no class code is pending', (tester) async {
      await tester.runAsync(
        () => SpaceCodeRepo.setDestination('/?right=settings'),
      );
      await pumpLanding(tester);
      expect(find.text('Get started'), findsOneWidget);
      expect(find.byType(ClassCodeNotice), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      await unmount(tester);
    });
  });
}
