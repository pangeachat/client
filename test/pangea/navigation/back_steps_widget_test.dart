import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/completed_analytics_practice_exercises_view.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
}

/// What the app's own pages tell Android's Back (where it then goes is in
/// back_steps_test.dart).
void main() {
  late Client client;
  late SharedPreferences store;

  setUp(() async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    BackSteps.instance.clear();
  });
  tearDown(() => client.dispose());

  Future<GoRouter> pumpApp(
    WidgetTester tester,
    Widget Function(GoRouterState) page,
  ) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, state) => page(state))],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return router;
  }

  /// The wait for the learner's profile runs out.
  Future<void> waitForProfile(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 30));

  testWidgets('the workspace reports each screen it shows', (tester) async {
    final router = await pumpApp(
      tester,
      (state) => WorkspaceShell(state: state, sideView: const SizedBox()),
    );
    router.go('/?left=newprivatechat');
    await tester.pump(const Duration(seconds: 1));

    expect(BackSteps.instance.back().toString(), '/');
    await waitForProfile(tester);
  });

  testWidgets('Done leaves a finished practice session for good', (
    tester,
  ) async {
    final practice = Uri.parse('/?right=practice:vocab');
    BackSteps.instance.show(practice, parseOpenPanels(practice).right);
    final router = await pumpApp(
      tester,
      (_) => Scaffold(
        body: CompletedAnalyticsPracticeExercisesView(
          session: AnalyticsPracticeSessionModel(
            type: ConstructTypeEnum.vocab,
            practiceTargets: const [],
            userL1: 'en',
            userL2: 'es',
          ),
          earnedXp: null,
          launchSession: () {},
          levelProgress: Future.value(0),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(seconds: 1));
    final list = router.state.uri;
    BackSteps.instance.show(list, parseOpenPanels(list).right);

    expect(BackSteps.instance.back().toString(), '/');
    await waitForProfile(tester);
  });
}
