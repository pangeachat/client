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

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/class_code_notice.dart';
import 'package:fluffychat/routes/home/login/login.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';
import 'package:fluffychat/routes/home/p_sso_button.dart';
import 'package:fluffychat/routes/home/signup/signup.dart';

/// An invited student is steered to the invited address (#9884), and a teacher
/// who opened a claim link to the one they asked for the course from
/// (.github#1101).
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

  final hint = http.Response(
    jsonEncode({'course_name': 'Spanish 101', 'invited_email': invited}),
    200,
  );

  Widget signupPage({bool withEmail = false, MockClientHandler? answer}) =>
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        // The app's fields have an outline, with the label across its top.
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(
            context,
            Brightness.light,
            Colors.deepPurple,
          ),
          child: child!,
        ),
        home: SignupPage(
          withEmail: withEmail,
          invitationApi: StudentInvitationApi(
            homeserver: Uri.parse('https://matrix.example.org'),
            httpClient: MockClient(answer ?? (_) async => hint),
          ),
        ),
      );

  Widget landing({MockClientHandler? answer}) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: LoginOrSignupView(
      invitationApi: StudentInvitationApi(
        homeserver: Uri.parse('https://matrix.example.org'),
        httpClient: MockClient(answer ?? (_) async => hint),
      ),
    ),
  );

  // The carousel autoplays on a timer, so the landing is torn down before
  // each landing test ends.
  Future<void> pumpLanding(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(page);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }

  // #10105: the landing shows the course card, above Get started, only for an
  // emailed invitation, in place of the "Join with your code" pop-up.
  testWidgets('a student invitation shows the course card on the landing, '
      'above Get started', (tester) async {
    await pumpLanding(tester, landing());
    expect(find.text('Join Spanish 101'), findsOneWidget);
    expect(find.text('Use $invited so your class finds you.'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(InvitationNotice)).dy,
      lessThan(tester.getTopLeft(find.text('Get started')).dy),
    );
    expect(find.byType(Dialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an invitation the server no longer knows leaves the landing '
      'without a card', (tester) async {
    await pumpLanding(
      tester,
      landing(answer: (_) async => http.Response('{}', 404)),
    );
    expect(find.byType(InvitationNotice), findsNothing);
    expect(find.byType(ClassCodeNotice), findsNothing);
    expect(find.text('Get started'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> pumpEmailForm(WidgetTester tester) async {
    await tester.pumpWidget(signupPage(withEmail: true));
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

  // #10105: a line under the field says why the invited address is there,
  // and becomes a warning, never an error, once another address is typed.
  testWidgets('the email field explains the invited address and warns, '
      'without blocking, about another one', (tester) async {
    await pumpEmailForm(tester);
    expect(
      find.text('This is the address your course invitation was sent to.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextFormField).at(1), 'ana@gmail.com');
    await tester.pump();
    expect(
      find.text('This is the address your course invitation was sent to.'),
      findsNothing,
    );
    expect(
      find.text(
        "Not using $invited? You'll still join the course, but your teacher "
        'will need to approve this address.',
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(1), invited);
    await tester.pump();
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
  });

  testWidgets('a late answer leaves a typed address alone', (tester) async {
    final answer = Completer<http.Response>();
    await tester.pumpWidget(
      signupPage(withEmail: true, answer: (_) => answer.future),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'ana@gmail.com');
    answer.complete(hint);
    await tester.pumpAndSettle();

    expect(find.text('ana@gmail.com'), findsOneWidget);
    expect(find.text(invited), findsNothing);
  });

  testWidgets(
    'another address asks first, and closing the question stays on the form '
    '(iOS)',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await pumpEmailForm(tester);
      await submit(tester, email: 'ana@gmail.com');

      expect(find.text('Not using $invited?'), findsOneWidget);
      // Once in the question, once in the warning under the field.
      expect(
        find.textContaining('your teacher will need to approve this address'),
        findsNWidgets(2),
      );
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

  testWidgets('a phone on its side scrolls from the whole username label to '
      'Create account', (tester) async {
    tester.view.physicalSize = const Size(667, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpEmailForm(tester);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextFormField).first, 'Ana');
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Your username')).top,
      greaterThanOrEqualTo(
        tester.getRect(find.byType(SingleChildScrollView)).top,
      ),
    );

    final button = find.widgetWithText(ElevatedButton, 'Create account');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(tester.getRect(button).bottom, lessThanOrEqualTo(320));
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

  group('a teacher who opened a claim link', () {
    const claim = PendingInvitation('3f2b8c1e', claimCode: 'abc2def');

    setUp(() async {
      await SpaceCodeRepo.clearPendingInvitation();
      await SpaceCodeRepo.setDestination(
        PRoutes.joinWithCode(claim.claimCode!),
      );
      await SpaceCodeRepo.setPendingCourseInvitation(claim);
    });
    tearDown(() async {
      await SpaceCodeRepo.clearDestination();
      await SpaceCodeRepo.clearPendingCourseInvitation();
    });

    testWidgets('sees the course and the address to use, email first, and '
        'nothing about approval', (tester) async {
      await tester.pumpWidget(signupPage());
      await tester.pumpAndSettle();

      expect(find.text('Join Spanish 101'), findsOneWidget);
      // #10105: the sign-up page names the address the course was set up
      // for, without saying another address cannot claim it.
      expect(
        find.text('Your course was set up for $invited.'),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('With Email')).dy,
        lessThan(tester.getTopLeft(find.text('With Apple')).dy),
      );
      expect(find.textContaining('approve'), findsNothing);
    });

    testWidgets('sees the course and the address on the landing', (
      tester,
    ) async {
      await pumpLanding(tester, landing());
      expect(find.text('Join Spanish 101'), findsOneWidget);
      expect(
        find.text(
          'Your course is waiting. Create your account with $invited.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('sees the card on the login page too', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Login(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InvitationNotice), findsOneWidget);
    });

    testWidgets('once the course is taken, sees the student invitation opened '
        'before it', (tester) async {
      await SpaceCodeRepo.setPendingInvitation(pending);
      await tester.pumpWidget(
        // A claim link is looked up with a POST, a student's with a GET.
        signupPage(
          answer: (request) async =>
              request.method == 'POST' ? http.Response('{}', 404) : hint,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ClassCodeNotice), findsNothing);
      expect(
        find.text('Use $invited so your class finds you.'),
        findsOneWidget,
      );
      expect(find.textContaining('hide your email with Apple'), findsOneWidget);
    });

    testWidgets('another address asks first, and continuing signs up with it', (
      tester,
    ) async {
      await pumpEmailForm(tester);
      expect(find.text(invited), findsOneWidget);
      await submit(tester, email: 'ana@gmail.com');

      expect(find.text('Not using $invited?'), findsOneWidget);
      expect(find.text("You'll still join the course."), findsOneWidget);
      // The warning under the field says the same, as one line.
      expect(
        find.text("Not using $invited? You'll still join the course."),
        findsOneWidget,
      );
      expect(signupStarted, isFalse);

      await tester.tap(find.text('Continue anyway'));
      await tester.pumpAndSettle();
      expect(signupStarted, isTrue);
      expect(find.text('ana@gmail.com'), findsOneWidget);
    });
  });

  for (final page in {
    'signup': const SignupPage(),
    'login': const Login(),
  }.entries) {
    testWidgets('large text scrolls the ${page.key} page instead of squeezing '
        'the card', (tester) async {
      tester.view.physicalSize = const Size(390, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: page.value,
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
}
