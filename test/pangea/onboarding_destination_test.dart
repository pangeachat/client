import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/navigation/legacy_redirects.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/registration/create_pangea_account_page.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'get_test_client.dart';
import 'onboarding_tests/taught_course.dart';

class FakeClient implements Client {
  @override
  bool isLogged() => true;
  @override
  String get clientName => 'qa';
  @override
  String get userID => '@qa:example.org';
  @override
  final Map<String, BasicEvent> accountData = {};
  @override
  final List<Room> rooms = [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeUser implements UserController {
  bool finished = false;
  @override
  DateTime? createdAt;
  @override
  Future<bool> get finishedOnboarding async => finished;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeController implements PangeaController {
  final user = FakeUser();
  @override
  UserController get userController => user;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMatrix implements MatrixState {
  final Matrix matrixWidget;
  FakeMatrix(this.matrixWidget);
  @override
  Matrix get widget => matrixWidget;
  @override
  Client get client => matrixWidget.clients.first;
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      'FakeMatrix';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Runs [action] at the end of the first frame in which [shown] finds a widget:
/// where a class link's `router.go` from app_links lands when it opened the app.
void runAfterFirstFrameShowing(Finder shown, VoidCallback action) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (shown.evaluate().isNotEmpty) return action();
    WidgetsBinding.instance.scheduleFrame();
    runAfterFirstFrameShowing(shown, action);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late Directory temp;
  late Client teacher;
  setUpAll(() async {
    teacher = await getTestClient();
    addCourse(teacher, id: '!course:x', l2: 'es');
    temp = await Directory.systemTemp.createTemp('onboarding_destination_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
    await GetStorage.init('class_storage');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  tearDownAll(() async {
    await teacher.dispose();
    await temp.delete(recursive: true);
  });
  tearDown(() {
    PAuthGaurd.pController = null;
  });

  for (final initial in ['/vj3pc8b', '/']) {
    testWidgets('unfinished onboarding retains the class on $initial', (
      tester,
    ) async {
      await tester.runAsync(() => SpaceCodeRepo.clearDestination());
      if (initial == '/') {
        await tester.runAsync(
          () => SpaceCodeRepo.setDestination(
            '/?left=addcoursepage:private.jvj3pc8b',
          ),
        );
      }
      final controller = FakeController();
      PAuthGaurd.pController = controller;
      final matrix = FakeMatrix(Matrix(clients: [FakeClient()], store: prefs));
      final router = GoRouter(
        initialLocation: initial,
        redirect: (_, state) => LegacyRedirects.handle(state.uri),
        routes: [
          GoRoute(
            path: '/',
            redirect: PAuthGaurd.roomsRedirect,
            builder: (_, _) => const Text('World'),
          ),
          GoRoute(
            path: '/registration',
            builder: (_, _) => const Text('Registration'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: matrix,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/registration');
      expect(find.text('Registration'), findsOneWidget);
      expect(
        SpaceCodeRepo.destination,
        '/?left=addcoursepage:private.jvj3pc8b',
      );
      expect(SpaceCodeRepo.pendingJoinCode, 'vj3pc8b');
      // The saved destination is consumed once after setup finishes.
      controller.user.finished = true;
      router.go('/');
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.toString(),
        '/?left=addcoursepage:private.jvj3pc8b',
      );
      expect(SpaceCodeRepo.destination, isNull);
    });
  }

  group('account set-up page', () {
    late FakeController controller;
    late FakeMatrix matrix;

    setUp(() {
      controller = FakeController()..user.createdAt = DateTime(2026, 11, 1);
      PAuthGaurd.pController = controller;
      MatrixState.pangeaController = controller;
      matrix = FakeMatrix(Matrix(clients: [FakeClient()], store: prefs));
    });

    GoRouter routerFrom(String initial, {required Widget setUpPage}) =>
        GoRouter(
          initialLocation: initial,
          redirect: (_, state) => LegacyRedirects.handle(state.uri),
          routes: [
            GoRoute(
              path: '/',
              redirect: PAuthGaurd.roomsRedirect,
              builder: (_, _) => const Text('World'),
            ),
            GoRoute(
              path: '/registration',
              redirect: PAuthGaurd.registrationRedirect,
              pageBuilder: (_, state) =>
                  NoTransitionPage(key: state.pageKey, child: setUpPage),
            ),
            GoRoute(
              path: '/onboarding',
              redirect: PAuthGaurd.onboardingRedirect,
              pageBuilder: (_, state) => NoTransitionPage(
                key: state.pageKey,
                child: const Text('Onboarding'),
              ),
            ),
          ],
        );

    Future<void> pumpApp(WidgetTester tester, GoRouter router) async {
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: matrix,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a class link that opens the app lands on onboarding', (
      tester,
    ) async {
      await tester.runAsync(() => SpaceCodeRepo.clearDestination());
      final router = routerFrom(
        '/',
        setUpPage: const CreatePangeaAccountPage(),
      );
      runAfterFirstFrameShowing(
        find.byWidgetPredicate(
          (widget) =>
              widget is CreatePangeaAccountPage ||
              (widget is Text && widget.data == 'Onboarding'),
        ),
        () => router.go('/vj3pc8b'),
      );
      await pumpApp(tester, router);
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/onboarding',
      );
      expect(find.text('Onboarding'), findsOneWidget);
      expect(SpaceCodeRepo.pendingJoinCode, 'vj3pc8b');
    });

    testWidgets('an account with a creation date skips the set-up page', (
      tester,
    ) async {
      final router = routerFrom(
        '/registration',
        setUpPage: const Text('Set-up'),
      );
      await pumpApp(tester, router);
      expect(find.text('Onboarding'), findsOneWidget);
      expect(find.text('Set-up'), findsNothing);
    });

    for (final setUpPath in ['/registration', '/onboarding']) {
      testWidgets('a finished account opening $setUpPath goes on to the app', (
        tester,
      ) async {
        controller.user.finished = true;
        final router = routerFrom(setUpPath, setUpPage: const Text('Set-up'));
        await pumpApp(tester, router);
        expect(router.routerDelegate.currentConfiguration.uri.path, '/');
        expect(find.text('World'), findsOneWidget);
      });
    }

    // What the set-up page then does for it is in
    // create_pangea_account_page_test.dart.
    testWidgets('an account that teaches a course and has set nothing up is '
        'kept on the set-up page', (tester) async {
      matrix = FakeMatrix(Matrix(clients: [teacher], store: prefs));
      final router = routerFrom(
        '/registration',
        setUpPage: const Text('Set-up'),
      );
      await pumpApp(tester, router);
      expect(find.text('Set-up'), findsOneWidget);
      expect(find.text('Onboarding'), findsNothing);
    });

    /// A teacher, by the role it chose here; one by its courses is above.
    group('a teacher who skips onboarding', () {
      late FakeClient account;

      setUp(() {
        account = FakeClient()
          ..accountData[UserConstants.userProfile] = BasicEvent(
            type: UserConstants.userProfile,
            content: {
              UserConstants.userSettings: {
                UserConstants.selfIdentifiedRole: 'teacher',
              },
            },
          );
        matrix = FakeMatrix(Matrix(clients: [account], store: prefs));
      });

      testWidgets('opening the onboarding pages is sent to set-up', (
        tester,
      ) async {
        final router = routerFrom(
          '/onboarding',
          setUpPage: const Text('Set-up'),
        );
        await pumpApp(tester, router);
        expect(
          router.routerDelegate.currentConfiguration.uri.path,
          '/registration',
        );
        expect(find.text('Set-up'), findsOneWidget);
      });

      for (final path in ['/', '/registration', '/onboarding']) {
        testWidgets('set up in this session, opening $path goes into the app '
            'with no language', (tester) async {
          account.markTeacherSetUpHere();
          final router = routerFrom(path, setUpPage: const Text('Set-up'));
          await pumpApp(tester, router);
          expect(router.routerDelegate.currentConfiguration.uri.path, '/');
          expect(find.text('World'), findsOneWidget);
        });
      }

      testWidgets('keeps the onboarding pages it opened in this session, so '
          'a new teacher who picks the role there finishes them', (
        tester,
      ) async {
        account.accountData[PangeaEventTypes.onboardingProgress] = BasicEvent(
          type: PangeaEventTypes.onboardingProgress,
          content: {'started': true},
        );
        await account.markOnboardingStarted();
        final router = routerFrom(
          '/onboarding',
          setUpPage: const Text('Set-up'),
        );
        await pumpApp(tester, router);
        expect(find.text('Onboarding'), findsOneWidget);
        expect(find.text('Set-up'), findsNothing);
      });
    });

    testWidgets('an account without a creation date gets the set-up page', (
      tester,
    ) async {
      controller.user.createdAt = null;
      final router = routerFrom(
        '/registration',
        setUpPage: const Text('Set-up'),
      );
      await pumpApp(tester, router);
      expect(find.text('Set-up'), findsOneWidget);
      expect(find.text('Onboarding'), findsNothing);
    });
  });
}
