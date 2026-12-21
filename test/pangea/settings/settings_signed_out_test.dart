import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/settings/settings.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';

/// CLIENT-FAW: the settings page can rebuild once more after sign-out, when
/// the client has no user. It must build without reading a user id. The same
/// harness checks the menu's pages (#9791).

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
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

class _UserController implements UserController {
  @override
  bool get showDeveloperOptions => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PangeaController implements PangeaController {
  @override
  final UserController userController = _UserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'settings_signed_out',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = _PangeaController();
  });

  Future<void> pumpSettings(WidgetTester tester, Client client) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const Settings())],
    );
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    // L10n loads deferred, so the page builds a frame after the app does.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('builds after sign-out without a user id', (tester) async {
    final client = await tester.runAsync(() async {
      final client = await getTestClient();
      await client.logout();
      return client;
    });
    addTearDown(() => tester.runAsync(client!.dispose));
    expect(client!.userID, isNull);

    await pumpSettings(tester, client);

    expect(tester.takeException(), isNull);
    expect(find.byType(Settings), findsOneWidget);
    final controller = tester.state<SettingsController>(find.byType(Settings));
    expect(controller.profileFuture, isNull);
  });

  // #9791 — Audio replaced the Chats page and sits between "Change your
  // style" and "Notifications".
  testWidgets('lists Audio after style and before notifications, no Chat', (
    tester,
  ) async {
    final client = await tester.runAsync(() async {
      final client = await getTestClient();
      await client.logout();
      return client;
    });
    addTearDown(() => tester.runAsync(client!.dispose));

    await pumpSettings(tester, client!);

    double top(String title) => tester
        .getTopLeft(
          find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
        )
        .dy;
    expect(top('Change your style'), lessThan(top('Audio')));
    expect(top('Audio'), lessThan(top('Notifications')));
    expect(find.text('Chat'), findsNothing);
  });
}
