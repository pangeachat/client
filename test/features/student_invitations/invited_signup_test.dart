import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/p_sso_button.dart';
import 'package:fluffychat/routes/home/signup/signup.dart';

/// An invited student is steered to the invited address (#9884).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const invited = 'ana@school.edu';
  const pending = PendingInvitation('Q2xhc3NJbnZpdGUtMDAx_-');

  // Signing up starts by forgetting the stored login method.
  var signupStarted = false;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('invited_signup');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (methodCall) async {
            if (methodCall.method == 'delete') signupStarted = true;
            return null;
          },
        );
    await GetStorage.init('class_storage');
    dotenv.testLoad(mergeWith: {'SYNAPSE_URL': 'https://matrix.example.org'});
    await lookupL10n(const Locale('en'));
  });

  setUp(() {
    signupStarted = false;
    return SpaceCodeRepo.setPendingInvitation(pending);
  });
  tearDown(SpaceCodeRepo.clearPendingInvitation);

  Future<void> pumpEmailForm(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: SignupPage(
          withEmail: true,
          invitationApi: StudentInvitationApi(
            homeserver: Uri.parse('https://matrix.example.org'),
            httpClient: MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'course_name': 'Spanish 101',
                  'invited_email': invited,
                }),
                200,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, {required String email}) async {
    await tester.enterText(find.byType(TextFormField).at(0), 'Ana');
    await tester.enterText(find.byType(TextFormField).at(1), email);
    await tester.enterText(find.byType(TextFormField).at(2), 'password1');
    await tester.pump();
    await tester.tap(find.text('Create account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the email form opens with the invited address', (tester) async {
    await pumpEmailForm(tester);
    expect(find.text(invited), findsOneWidget);
  });

  testWidgets(
    'another address asks first, and closing the question stays on the form '
    '(iOS)',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await pumpEmailForm(tester);
      await submit(tester, email: 'ana@gmail.com');

      expect(find.text('Not using $invited?'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text('Not using $invited?'), findsNothing);
      expect(find.text('ana@gmail.com'), findsOneWidget);
      expect(signupStarted, isFalse);
    },
  );

  testWidgets(
    'another address asks first, and closing the question stays on the form '
    '(Android)',
    (tester) async {
      await pumpEmailForm(tester);
      await submit(tester, email: 'ana@gmail.com');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text('Not using $invited?'), findsNothing);
      expect(signupStarted, isFalse);
    },
  );

  testWidgets('using the invited address signs up with it', (tester) async {
    await pumpEmailForm(tester);
    await submit(tester, email: 'ana@gmail.com');
    expect(signupStarted, isFalse);

    await tester.tap(find.text('Use $invited'));
    await tester.pumpAndSettle();
    expect(signupStarted, isTrue);
    expect(find.text(invited), findsOneWidget);
    expect(find.text('ana@gmail.com'), findsNothing);
  });

  testWidgets('continuing anyway signs up with the typed address', (
    tester,
  ) async {
    await pumpEmailForm(tester);
    await submit(tester, email: 'ana@gmail.com');
    expect(signupStarted, isFalse);

    await tester.tap(find.text('Continue anyway'));
    await tester.pumpAndSettle();
    expect(signupStarted, isTrue);
    expect(find.text('ana@gmail.com'), findsOneWidget);
  });

  testWidgets('the invited address in other case signs up without asking', (
    tester,
  ) async {
    await pumpEmailForm(tester);
    await submit(tester, email: 'Ana@School.edu');

    expect(find.text('Not using $invited?'), findsNothing);
    expect(signupStarted, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('without an invitation the address is empty', (tester) async {
    await SpaceCodeRepo.clearPendingInvitation();
    await pumpEmailForm(tester);
    expect(find.text(invited), findsNothing);
  });

  for (final isInvited in [true, false]) {
    testWidgets(
      isInvited
          ? 'an invited student sees email first and Apple last'
          : 'anyone else sees Apple first',
      (tester) async {
        if (!isInvited) await SpaceCodeRepo.clearPendingInvitation();
        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: SignupPage(),
          ),
        );
        await tester.pumpAndSettle();

        final email = tester.getTopLeft(find.text('With Email')).dy;
        final apple = tester.getTopLeft(find.text('With Apple')).dy;
        expect(email < apple, isInvited);
        expect(
          find.textContaining('hide your email with Apple'),
          isInvited ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  testWidgets('a withdrawn invitation puts the usual order back', (
    tester,
  ) async {
    final answer = Completer<http.Response>();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: SignupPage(
          invitationApi: StudentInvitationApi(
            homeserver: Uri.parse('https://matrix.example.org'),
            httpClient: MockClient((_) => answer.future),
          ),
        ),
      ),
    );
    State apple() => tester.state(
      find.ancestor(
        of: find.text('With Apple'),
        matching: find.byType(PangeaSsoButton),
      ),
    );
    await tester.pumpAndSettle();
    final before = apple();
    answer.complete(http.Response('{}', 404));
    await tester.pumpAndSettle();

    // A sign-in in progress survives the reorder.
    expect(apple(), same(before));

    expect(
      tester.getTopLeft(find.text('With Apple')).dy,
      lessThan(tester.getTopLeft(find.text('With Email')).dy),
    );
    expect(find.textContaining('hide your email with Apple'), findsNothing);
  });

  testWidgets('large text scrolls the page instead of squeezing the card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: SignupPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final card = find.byType(InvitationNotice);
    final viewport = find.ancestor(
      of: card,
      matching: find.byType(SingleChildScrollView),
    );
    expect(
      tester.getRect(viewport).height,
      greaterThan(tester.getRect(card).height),
    );
  });
}
