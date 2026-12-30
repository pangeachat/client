import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/notifications/enable_notifications_dialog.dart';
import 'package:fluffychat/features/notifications/notifications_prompt.dart';
import 'package:fluffychat/features/notifications/notifications_request_repo.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/local_notifications_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import '../get_test_client.dart';
import '../tutorials/fake_tutorial_progress.dart';

/// A learner whose notifications are off is asked to turn them on when the
/// app opens, so one who signs in on a new device is asked without opening a
/// course or Settings first (#10410, get-the-app.instructions.md). The iOS
/// app only: Android asks at app open for calls, and a browser is not asked.

class _LoadedUserController implements UserController {
  @override
  Completer<void> initCompleter = Completer<void>()..complete();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The tutorial backfill reads the signed-in client off this.
class _ClientMatrixState extends MatrixState {
  _ClientMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

class _TestPangeaController implements PangeaController {
  _TestPangeaController(Client client)
    : matrixState = _ClientMatrixState(client);

  @override
  final MatrixState matrixState;

  @override
  final _LoadedUserController userController = _LoadedUserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  const introductionsSeen = {
    TutorialEnum.welcome,
    TutorialEnum.worldMap,
    TutorialEnum.coursePlan,
  };
  final onIOS = TargetPlatformVariant.only(TargetPlatform.iOS);
  const denied = 0; // PermissionStatus.denied
  const granted = 1; // PermissionStatus.granted
  final appTutorials = MatrixState.tutorialOverlayController;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final navigator = GlobalKey<NavigatorState>();

  late Client client;
  late SharedPreferences store;
  late int permission;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('notif_app_open');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (methodCall) async => tempDir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async =>
          call.method == 'checkPermissionStatus' ? permission : null,
    );
    // MatrixState reads the homeserver from the environment on dispose.
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    // Loading a translation is real async work, which a test body's fake
    // clock never runs.
    await lookupL10n(const Locale('en'));
    // The dialog's image comes from a cached network image, whose cache keeps
    // its index in sqflite.
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await GetStorage.init('notifications_request_storage');
    await GetStorage('notifications_request_storage').erase();
    OpenDialogs.instance.reset();
    permission = denied;
    MatrixState.tutorialOverlayController = TutorialOverlayController(
      progress: const FakeTutorialProgress(seen: introductionsSeen),
    );
    client = await getTestClient();
    MatrixState.pangeaController = _TestPangeaController(client);
    // The backfill is an app-wide singleton keyed by user. Resolving it here,
    // on the real clock, keeps its future out of any one test's fake clock.
    await TutorialSeenBackfill.instance.ensureResolved();
  });

  tearDown(() async {
    MatrixState.tutorialOverlayController = appTutorials;
    await client.dispose();
  });

  /// L10n resolves on the fake clock; the tutorial backfill, the permission
  /// check and the storage reads run on real time. The two clocks take turns.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump();
  }

  Future<void> openApp(WidgetTester tester) async {
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [OpenDialogs.instance.observer()],
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(body: NotificationsPrompt()),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> closeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The dialog's image cache schedules a cleanup ten seconds out.
    await tester.pump(const Duration(seconds: 11));
  }

  /// Answers the open dialog as its "not now" does, and lets the answer save.
  Future<void> dismiss(WidgetTester tester) async {
    navigator.currentState!.pop(OkCancelResult.cancel);
    await settle(tester);
  }

  final prompt = find.byType(EnableNotificationsDialog);

  testWidgets('a learner whose notifications are off is asked when the app '
      'opens, and not again on the next open', (tester) async {
    await openApp(tester);
    expect(prompt, findsOneWidget);

    await dismiss(tester);
    expect(prompt, findsNothing);
    expect(
      await tester.runAsync(
        () => NotificationsRequestRepo.canShowRequest(userId),
      ),
      isFalse,
    );

    await closeApp(tester);
    await openApp(tester);
    expect(prompt, findsNothing);
    await closeApp(tester);
  }, variant: onIOS);

  testWidgets('a learner whose notifications are on is not asked', (
    tester,
  ) async {
    permission = granted;
    await openApp(tester);
    expect(prompt, findsNothing);
  }, variant: onIOS);

  testWidgets('gives way to the world-map greeting still to come, and that '
      'open does not count as an ask', (tester) async {
    MatrixState.tutorialOverlayController = TutorialOverlayController(
      progress: const FakeTutorialProgress(),
    );
    await openApp(tester);
    expect(prompt, findsNothing);
    expect(
      await tester.runAsync(
        () => NotificationsRequestRepo.canShowRequest(userId),
      ),
      isTrue,
    );
  }, variant: onIOS);

  testWidgets('waits for a dialog that is already open, then asks', (
    tester,
  ) async {
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [OpenDialogs.instance.observer()],
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const AlertDialog(title: Text('another dialog')),
      ),
    );
    await tester.pumpAndSettle();

    await openApp(tester);
    expect(find.text('another dialog'), findsOneWidget);
    expect(prompt, findsNothing);

    navigator.currentState!.pop();
    await settle(tester);
    expect(prompt, findsOneWidget);

    await dismiss(tester);
    await closeApp(tester);
  }, variant: onIOS);

  testWidgets('a course page that asks first is the only ask: the app-open '
      'prompt does not follow it', (tester) async {
    final shellUp = ValueNotifier(false);
    addTearDown(shellUp.dispose);
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [OpenDialogs.instance.observer()],
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: shellUp,
              builder: (_, up, _) =>
                  up ? const NotificationsPrompt() : const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final matrix = tester.state<TestMatrixState>(find.byType(TestMatrix));
    unawaited(matrix.showEnableNotificationsDialog(navigator.currentContext!));
    await settle(tester);
    expect(prompt, findsOneWidget);

    // The app-open prompt arrives while the course page's ask is open.
    shellUp.value = true;
    await settle(tester);
    expect(prompt, findsOneWidget);

    await dismiss(tester);
    expect(prompt, findsNothing);
    await closeApp(tester);
  }, variant: onIOS);

  testWidgets(
    'the Android app is not asked here: it asks at app open for calls',
    (tester) async {
      await openApp(tester);
      expect(prompt, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('a returning learner who has the course introduction still to '
      'see is asked all the same', (tester) async {
    MatrixState.tutorialOverlayController = TutorialOverlayController(
      progress: const FakeTutorialProgress(
        seen: {TutorialEnum.welcome, TutorialEnum.worldMap},
      ),
    );
    await openApp(tester);
    expect(prompt, findsOneWidget);
    await dismiss(tester);
    await closeApp(tester);
  }, variant: onIOS);
}
