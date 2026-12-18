import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' show Client, LoginState, LoginType;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../utils/test_client.dart';
import 'fake_pangea_controller.dart';

/// Keeps [MatrixState]'s real `getLoginClient` guard but skips `initState`
/// (and therefore `initMatrix()`), which wires background push, notification
/// listeners and the Pangea controller — none of which the guard reads, and
/// none of which stand up under `flutter test`. Mirrors
/// `matrix_state_client_no_accounts_test.dart`.
class _TestMatrixState extends MatrixState {
  /// Why the next login client can't be made, or null when it can.
  Object? creationFailure;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Future<Client> createLoginClient() async {
    final failure = creationFailure;
    if (failure != null) throw failure;
    return prepareTestClient();
  }
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

/// Records who the app says signed in and goes no further: what follows a
/// sign-in starts speech, push and analytics, which need plugins.
class _SignInRecorder extends FakePangeaController {
  final List<String?> signedInUsers = [];

  @override
  Future<void> handleLoginStateChange(
    LoginState state,
    String? userID,
    BuildContext context,
  ) {
    signedInUsers.add(userID);
    return Completer<void>().future;
  }
}

/// Fails where the app records a sign-in, as when the analytics update throws.
class _SignInRecordFails extends FakePangeaController {
  _SignInRecordFails({
    required super.client,
    required super.finishedOnboarding,
  });

  @override
  Future<void> handleLoginStateChange(
    LoginState state,
    String? userID,
    BuildContext context,
  ) => Future.error(StateError('analytics unavailable'));
}

/// #8514 — logging out, then immediately logging in as a different account,
/// left the login dialog stuck on "Finalizing..." forever.
///
/// The `loggedOut` listener installed by `_registerSubs` awaits unrelated
/// async work (the analytics update in `handleLoginStateChange`) BEFORE it
/// removes the logged-out client from `Matrix.clients`. If a new login starts
/// during that window, `getLoginClient()` used to see the stale, not-yet-
/// removed client and reuse it — leaving the new login with no
/// `onLoginStateChanged` listener to close the dialog on success.
///
/// `MatrixState.canReuseClientForLogin` now also refuses reuse while the
/// client is marked as tearing down, closing that window.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeserver.notexisting'},
    );
    final tempDir = await Directory.systemTemp.createTemp('matrix_state');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (m) async => tempDir.path,
    );
    // A signed-in account's services watch the connection.
    messenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
    await GetStorage.init('env_override');
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    client = await prepareTestClient();
  });

  tearDownAll(() async {
    await client.dispose();
  });

  Future<_TestMatrixState> pumpMatrix(
    WidgetTester tester,
    List<Client> clients,
  ) async {
    await tester.pumpWidget(
      _TestMatrix(clients: clients, store: store, child: const SizedBox()),
    );
    return tester.state<_TestMatrixState>(find.byType(_TestMatrix));
  }

  testWidgets('reuses the logged-out client once its teardown is not pending', (
    tester,
  ) async {
    final state = await pumpMatrix(tester, <Client>[client]);

    expect(state.canReuseClientForLogin, isTrue);
  });

  testWidgets('refuses to reuse a client still unwinding a loggedOut event', (
    tester,
  ) async {
    final state = await pumpMatrix(tester, <Client>[client]);

    // What `_registerSubs`'s listener does the instant it observes
    // `loggedOut`, before it awaits `handleLoginStateChange` and removes
    // the client from `Matrix.clients`.
    state.markClientTearingDownForTest(client.clientName);

    expect(state.canReuseClientForLogin, isFalse);
  });

  /// #10169 — an account that had just signed up sat on an empty map, loading
  /// for good.
  ///
  /// Signing out leaves no client, so the next page to ask for one has it
  /// made. The login page and its email page both ask as they open, and the
  /// second opened while the first one's client was still being made. Each got
  /// its own: the sign-up ran on one, and the app then showed the other, which
  /// nobody was signed in to.
  group('two pages that ask for a login client at once', () {
    /// The app after its only account signed out.
    Future<_TestMatrixState> pumpSignedOut(WidgetTester tester) async {
      final clients = <Client>[client];
      final state = await pumpMatrix(tester, clients);
      expect(state.client, same(client));
      clients.remove(client);
      return state;
    }

    testWidgets('get the same one', (tester) async {
      final state = await pumpSignedOut(tester);

      await tester.runAsync(() async {
        final [first, second] = await Future.wait([
          state.getLoginClient(),
          state.getLoginClient(),
        ]);
        addTearDown(first.dispose);

        expect(second, same(first));
        expect(state.widget.clients, [same(first)]);
      });
    });

    testWidgets('leave the app on the account that signs in next', (
      tester,
    ) async {
      final state = await pumpSignedOut(tester);
      final signIns = _SignInRecorder();
      MatrixState.pangeaController = signIns;

      await tester.runAsync(() async {
        await Future.wait([state.getLoginClient(), state.getLoginClient()]);

        // The sign-up page asks for itself, once the login pages are closed.
        final signUpClient = await state.getLoginClient();
        addTearDown(signUpClient.dispose);
        await signUpClient.login(LoginType.mLoginToken, token: 'token');

        expect(signUpClient.userID, isNotNull);
        expect(state.client, same(signUpClient));
        expect(signIns.signedInUsers, [signUpClient.userID]);
      });
    });

    testWidgets('keep the account when recording the sign-in fails', (
      tester,
    ) async {
      final state = await pumpSignedOut(tester);
      addTearDown(() => store.remove(ClientManager.clientNamespace));
      final reports = <String>[];
      final debugPrintBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('error message:') ?? false) {
          reports.add(message!);
        }
      };

      try {
        await tester.runAsync(() async {
          // Made here: one made on the test's fake clock never wakes this
          // wait.
          final landing = Completer<void>();
          final signUpClient = await state.getLoginClient();
          addTearDown(signUpClient.dispose);
          MatrixState.pangeaController = _SignInRecordFails(
            client: signUpClient,
            // Stops here: choosing the landing page needs the app's router.
            finishedOnboarding: () {
              landing.complete();
              return Completer<bool>().future;
            },
          );
          await signUpClient.login(LoginType.mLoginToken, token: 'token');
          await landing.future.timeout(const Duration(seconds: 10));

          expect(reports, [contains('analytics unavailable')]);
          expect(
            store.getStringList(ClientManager.clientNamespace),
            contains(signUpClient.clientName),
          );
          expect(state.client, same(signUpClient));
        });
      } finally {
        debugPrint = debugPrintBefore;
      }
    });

    testWidgets('can ask again when it could not be made', (tester) async {
      final state = await pumpSignedOut(tester);

      await tester.runAsync(() async {
        state.creationFailure = StateError('no room for a database');
        await expectLater(
          Future.wait([state.getLoginClient(), state.getLoginClient()]),
          throwsStateError,
        );

        state.creationFailure = null;
        final retried = await state.getLoginClient();
        addTearDown(retried.dispose);

        expect(state.widget.clients, [same(retried)]);
      });
    });
  });
}
