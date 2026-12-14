import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Profile;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/registration/create_pangea_account_page.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'taught_course.dart';

class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}

/// The loading page before onboarding is reached by a redirect, so nothing is
/// behind it, and an account without an L2 is sent back to it. It sends a
/// learner on to onboarding and a teacher into the app. When account setup
/// fails, its ways on are Try again and Log out. See
/// `onboarding.instructions.md`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    client = await getTestClient();
    MatrixState.pangeaController = PangeaController(
      matrixState: _FakeMatrixState(client),
    );
  });

  tearDownAll(() => client.dispose());

  testWidgets('a failed setup offers Try again and Log out', (tester) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const CreatePangeaAccountPage(),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    // The creation date is never seen in a sync here, so the save times out.
    await tester.pump(const Duration(seconds: 31));

    final l10n = L10n.of(tester.element(find.byType(CreatePangeaAccountPage)));
    expect(find.byType(OnboardingAccountLine), findsOneWidget);
    expect(find.text(l10n.accountSetupFailedHelp), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.tryAgain), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.cancel), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, l10n.logout));
    await tester.pumpAndSettle();

    // Log out goes through the shared logout flow, which asks first.
    expect(find.text(l10n.areYouSureYouWantToLogout), findsOneWidget);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
  });

  testWidgets('setup finishes after the page has closed', (tester) async {
    final controller = _FakePangeaController();
    MatrixState.pangeaController = controller;
    final errors = <String>[];
    final debugPrintBefore = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('error message:') ?? false) errors.add(message!);
    };

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const CreatePangeaAccountPage(),
        ),
      ),
    );
    // The localizations load before the page is built.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(find.byType(CreatePangeaAccountPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.userController.saved.complete();
    // Also lets the account line's email lookup, on the fake server, finish.
    await tester.pump(const Duration(milliseconds: 10));
    debugPrint = debugPrintBefore;

    expect(controller.subscriptionController.loadedFor, [client.userID]);
    expect(errors, isEmpty);
  });

  /// An account made elsewhere, such as on the teacher dashboard, that
  /// administers a course and has set nothing up (client#10026), and where the
  /// page sends it. Its answers are tested in taught_course_answers_test.dart;
  /// this is what the page does with them.
  group('an account that teaches a course', () {
    late Client teacher;
    late Client learner;
    late List<String> reports;

    setUp(() async {
      teacher = await getTestClient(name: 'teacher');
      // An account that teaches no course and chose no role. Made here, since
      // a test's own clock never lets the client's storage open.
      learner = await getTestClient(name: 'learner');
      addCourse(teacher, id: '!c:x', l2: 'es');
      final controller = _FakePangeaController();
      controller.userController.saved.complete();
      MatrixState.pangeaController = controller;
      reports = [];
    });

    tearDown(() async {
      await teacher.dispose();
      await learner.dispose();
    });

    /// Opens the set-up page for [account], the teacher unless given, with
    /// answers that [saveAll] gives, and returns where the page went. What it
    /// reports meanwhile goes to [reports].
    Future<String> setUpWith(
      WidgetTester tester,
      Future<bool> Function() saveAll, {
      Client? account,
    }) async {
      final debugPrintBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('error message:') ?? false) {
          reports.add(message!);
        }
      };
      addTearDown(() => debugPrint = debugPrintBefore);
      final router = GoRouter(
        initialLocation: '/registration',
        routes: [
          GoRoute(
            path: PRoutes.world,
            builder: (context, state) => const Text('World'),
          ),
          GoRoute(
            path: '/onboarding',
            builder: (context, state) => const Text('Onboarding'),
          ),
          GoRoute(
            path: '/registration',
            builder: (context, state) => CreatePangeaAccountPage(
              taughtCourseAnswers: (client) => _Answers(client, saveAll),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _FakeMatrixState(account ?? teacher),
          child: MaterialApp.router(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Also lets the account line's email lookup, on the fake server, finish.
      await tester.pump(const Duration(milliseconds: 10));
      debugPrint = debugPrintBefore;
      return router.routerDelegate.currentConfiguration.uri.path;
    }

    testWidgets('goes straight into the app when its courses answer '
        'everything', (tester) async {
      expect(await setUpWith(tester, () async => true), PRoutes.world);
      expect(teacher.teacherSetUpHere, isTrue);
      expect(reports, isEmpty);
    });

    testWidgets('goes into the app when its courses give no language, where '
        'the app asks for it', (tester) async {
      expect(await setUpWith(tester, () async => false), PRoutes.world);
      expect(teacher.teacherSetUpHere, isTrue);
      expect(reports, isEmpty);
    });

    testWidgets('unlike a learner, who goes on to the onboarding pages', (
      tester,
    ) async {
      var answered = false;
      final path = await setUpWith(tester, () async {
        answered = true;
        return true;
      }, account: learner);
      expect(path, '/onboarding');
      expect(answered, isFalse);
      expect(learner.teacherSetUpHere, isFalse);
      expect(reports, isEmpty);
    });

    testWidgets('offers Try again and Log out when saving the answers fails', (
      tester,
    ) async {
      final path = await setUpWith(
        tester,
        () async => throw Exception('save failed'),
      );
      expect(path, '/registration');
      final l10n = L10n.of(
        tester.element(find.byType(CreatePangeaAccountPage)),
      );
      expect(find.text(l10n.accountSetupFailedHelp), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.tryAgain), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.logout), findsOneWidget);
      expect(teacher.teacherSetUpHere, isFalse);
      expect(reports, hasLength(1));
    });

    testWidgets('stops without a report when the account logs out during '
        'set-up', (tester) async {
      await setUpWith(tester, () async {
        teacher.accessToken = null;
        throw Exception('M_UNKNOWN_TOKEN');
      });
      final l10n = L10n.of(
        tester.element(find.byType(CreatePangeaAccountPage)),
      );
      expect(find.text(l10n.accountSetupFailedHelp), findsNothing);
      expect(reports, isEmpty);
    });
  });
}

/// Answers from the courses as [_saveAll] gives them, with no server.
class _Answers extends TaughtCourseAnswers {
  _Answers(Client client, this._saveAll)
    : super(
        client: client,
        courseProvider: MockCourseProvider(),
        accountUpdater: SavedProfile(),
      );

  final Future<bool> Function() _saveAll;

  @override
  Future<bool> saveAll() => _saveAll();
}

class _FakePangeaController implements PangeaController {
  @override
  final _FakeUserController userController = _FakeUserController();

  @override
  final _FakeSubscriptionController subscriptionController =
      _FakeSubscriptionController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeUserController implements UserController {
  /// Completes the profile save that setup waits for.
  final saved = Completer<void>();

  @override
  Future<void> updateProfile(
    Profile Function(Profile) update, {
    waitForDataInSync = false,
  }) => saved.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSubscriptionController implements SubscriptionController {
  final loadedFor = <String?>[];

  @override
  Future<void> reinitialize(String? userID) async => loadedFor.add(userID);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
