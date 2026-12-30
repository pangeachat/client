import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:carousel_slider/carousel_slider.dart';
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

  StudentInvitationApi lookUp([MockClientHandler? answer]) =>
      StudentInvitationApi(
        homeserver: Uri.parse('https://matrix.example.org'),
        httpClient: MockClient(answer ?? (_) async => hint),
      );

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    // The app's theme: fields have an outline, with the label across its top,
    // and buttons are the app's size.
    builder: (context, child) => Theme(
      data: FluffyThemes.buildTheme(
        context,
        Brightness.light,
        Colors.deepPurple,
      ),
      child: child!,
    ),
    home: home,
  );

  Widget signupPage({
    bool withEmail = false,
    MockClientHandler? answer,
    StudentInvitationApi? api,
  }) => app(
    SignupPage(withEmail: withEmail, invitationApi: api ?? lookUp(answer)),
  );

  Widget landing({MockClientHandler? answer, StudentInvitationApi? api}) =>
      app(LoginOrSignupView(invitationApi: api ?? lookUp(answer)));

  /// Text a person sees and a screen reader reads: a line that keeps its room
  /// while hidden is neither.
  Finder shown(String text) =>
      find.bySemanticsLabel(RegExp(RegExp.escape(text)));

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

  testWidgets('a link opened while the landing is up shows its card at once', (
    tester,
  ) async {
    await SpaceCodeRepo.clearPendingInvitation();
    await pumpLanding(tester, landing());
    expect(find.byType(InvitationNotice), findsNothing);

    await SpaceCodeRepo.setPendingInvitation(pending);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Join Spanish 101'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // #10105: Get started and Login keep their place in the tree when the card
  // comes or goes, so keyboard and screen-reader focus on them stays.
  for (final appears in [true, false]) {
    testWidgets('focus on Login stays when the card '
        '${appears ? 'appears' : 'goes away'}', (tester) async {
      final answer = Completer<http.Response>();
      if (appears) await SpaceCodeRepo.clearPendingInvitation();
      await pumpLanding(tester, landing(answer: (_) => answer.future));
      Focus.of(tester.element(find.text('Login to my account'))).requestFocus();
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus;
      expect(focused, isNotNull);

      if (appears) await SpaceCodeRepo.setPendingInvitation(pending);
      answer.complete(appears ? hint : http.Response('{}', 404));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(
        find.byType(InvitationNotice),
        appears ? findsOneWidget : findsNothing,
      );
      expect(FocusManager.instance.primaryFocus, same(focused));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // #10105: the card takes its room from the carousel, never from Get started
  // and Login, and scrolls when the whole space above them is too short.
  final crowded = {
    const Size(375, 667): 2.0,
    const Size(393, 852): 2.0,
    const Size(844, 390): 1.0,
    const Size(683, 325): 1.0,
  };
  for (final MapEntry(key: window, value: textSize) in crowded.entries) {
    testWidgets('the card keeps Get started and Login on a '
        '${window.width.round()}x${window.height.round()} screen with text at '
        '${textSize}x', (tester) async {
      tester.view.physicalSize = window;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textSize;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await pumpLanding(tester, landing());

      expect(tester.takeException(), isNull);
      final getStarted = tester.getRect(
        find.widgetWithText(ElevatedButton, 'Get started'),
      );
      final login = tester.getRect(
        find.widgetWithText(ElevatedButton, 'Login to my account'),
      );
      expect(getStarted.top, greaterThanOrEqualTo(0));
      expect(login.bottom, lessThanOrEqualTo(window.height));
      final title = tester.getRect(find.text('Join Spanish 101'));
      expect(title.top, greaterThanOrEqualTo(0));
      expect(title.bottom, lessThanOrEqualTo(getStarted.top));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // #10105: the card keeps the room of its address line while the hint loads,
  // so on a crowded screen the carousel is not shown and then taken away.
  testWidgets('the carousel is not taken away when the course details '
      'arrive', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final answer = Completer<http.Response>();
    await pumpLanding(tester, landing(answer: (_) => answer.future));
    final carousels = find.byType(CarouselSlider).evaluate().length;
    final loading = tester.getSize(find.byType(InvitationNotice)).height;

    answer.complete(hint);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    expect(find.text('Join Spanish 101'), findsOneWidget);
    expect(
      find.byType(CarouselSlider).evaluate().length,
      greaterThanOrEqualTo(carousels),
    );
    expect(
      tester.getSize(find.byType(InvitationNotice)).height,
      lessThanOrEqualTo(loading),
    );
    await tester.pumpWidget(const SizedBox());
  });

  // #10105: the landing, the sign-up page's card and its form each show the
  // hint, and the claim hint is rate-limited per network address.
  testWidgets('the landing and the sign-up pages ask for the hint once', (
    tester,
  ) async {
    var asked = 0;
    final api = lookUp((_) async {
      asked++;
      return hint;
    });
    await pumpLanding(tester, landing(api: api));
    await tester.pumpWidget(signupPage(api: api));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(signupPage(withEmail: true, api: api));
    await tester.pumpAndSettle();

    expect(find.text(invited), findsOneWidget);
    expect(asked, 1);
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
  // Both keep their room, so the field stays where it is, and the warning is
  // announced as it appears.
  testWidgets('the email field explains the invited address and warns, '
      'without blocking, about another one', (tester) async {
    const why = 'This is the address your course invitation was sent to.';
    const approval =
        "You'll still join the course, but your teacher will need to approve "
        'this address.';
    final email = find.byType(TextFormField).at(1);
    await pumpEmailForm(tester);
    await tester.enterText(email, invited);
    await tester.pump();
    final field = tester.getRect(email);
    expect(shown(why), findsOneWidget);
    expect(shown(approval), findsNothing);

    await tester.enterText(email, 'ana@gmail.com');
    await tester.pump();
    expect(shown(why), findsNothing);
    expect(shown('Not using $invited?'), findsOneWidget);
    expect(shown(approval), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Not using $invited?')),
      isSemantics(isLiveRegion: true),
    );
    expect(tester.getRect(email), field);

    await tester.enterText(email, '');
    await tester.pump();
    expect(shown(why), findsNothing);
    expect(shown(approval), findsNothing);
    expect(tester.getRect(email), field);

    await tester.enterText(email, invited);
    await tester.pump();
    expect(shown(why), findsOneWidget);
    expect(shown(approval), findsNothing);
    expect(tester.getRect(email), field);
  });

  testWidgets('a late answer leaves a typed address alone, and warns about it '
      'at once', (tester) async {
    final answer = Completer<http.Response>();
    await tester.pumpWidget(
      signupPage(withEmail: true, answer: (_) => answer.future),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'ana@gmail.com');
    // The typed address is drawn before the answer comes.
    await tester.pumpAndSettle();
    answer.complete(hint);
    await tester.pumpAndSettle();

    expect(find.text('ana@gmail.com'), findsOneWidget);
    expect(find.text(invited), findsNothing);
    expect(shown('Not using $invited?'), findsOneWidget);
  });

  testWidgets(
    'another address asks first, and closing the question stays on the form '
    '(iOS)',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await pumpEmailForm(tester);
      await submit(tester, email: 'ana@gmail.com');

      expect(find.text('Continue anyway'), findsOneWidget);
      // Once in the question, once in the warning under the field.
      expect(find.text('Not using $invited?'), findsNWidgets(2));
      expect(
        find.textContaining('your teacher will need to approve this address'),
        findsNWidgets(2),
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text('Continue anyway'), findsNothing);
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

      expect(find.text('Continue anyway'), findsNothing);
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

    expect(find.text('Continue anyway'), findsNothing);
    expect(signupStarted, isTrue);
    await tester.pumpAndSettle();
  });

  // The stored invitation expires only when it is read, an hour after the
  // link, and a used or withdrawn one is cleared: the form reads it again, so
  // an address the device no longer holds an invitation for is neither
  // explained under the field nor asked about.
  testWidgets('an invitation the device no longer holds is not asked about', (
    tester,
  ) async {
    await pumpEmailForm(tester);
    await SpaceCodeRepo.clearPendingInvitation();
    await submit(tester, email: 'ana@gmail.com');

    expect(find.text('Continue anyway'), findsNothing);
    expect(shown('Not using $invited?'), findsNothing);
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
      expect(find.text('Your course was set up for $invited.'), findsOneWidget);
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
        find.text('Your course is waiting. Sign up or log in with $invited.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('sees the course and the address on the login page too', (
      tester,
    ) async {
      await tester.pumpWidget(app(Login(invitationApi: lookUp())));
      await tester.pumpAndSettle();
      expect(find.text('Join Spanish 101'), findsOneWidget);
      // #10105: the address the course was set up for, not one it needs.
      expect(find.text('Your course was set up for $invited.'), findsOneWidget);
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

      expect(find.text('Continue anyway'), findsOneWidget);
      // Once in the question, once in the warning under the field.
      expect(find.text('Not using $invited?'), findsNWidgets(2));
      expect(find.text("You'll still join the course."), findsNWidgets(2));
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
