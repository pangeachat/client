import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/world/user_cluster_view_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The view model only reads [updateDispatcher] off the analytics service.
class _FakeAnalyticsService implements AnalyticsDataService {
  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The level-up celebration sits on the badge that shows the target
/// language's level. A call credits whichever language was spoken, so a level
/// can be gained in another language; the badge must not celebrate it
/// (#10398).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    // The view model reaches ActivityPlanRepo, whose cache opens GetStorage.
    final tempDir = await Directory.systemTemp.createTemp('cluster_level_ups');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    client = await getTestClient();
  });

  tearDownAll(() => client.dispose());

  Future<List<LevelUpdate>> celebrated({
    required LanguageModel? userL2,
    bool subscribed = true,
  }) async {
    MatrixState.pangeaController = FakePangeaController(
      userL2: userL2,
      subscribed: subscribed,
    );
    final service = _FakeAnalyticsService();
    final viewModel = WorldUserClusterViewModel(
      analyticsService: service,
      client: client,
    );
    addTearDown(viewModel.dispose);

    final seen = <LevelUpdate>[];
    final subscription = viewModel.levelUpdates.listen(seen.add);
    addTearDown(subscription.cancel);

    final stream = service.updateDispatcher.levelUpdateStream;
    stream.add(const LevelUpdate(prevLevel: 1, newLevel: 2, language: 'en'));
    stream.add(const LevelUpdate(prevLevel: 3, newLevel: 4, language: 'es'));
    await pumpEventQueue();
    return seen;
  }

  test('only a level gained in the target language is celebrated', () async {
    final seen = await celebrated(
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );

    expect(seen.map((update) => update.language), ['es']);
    expect(seen.single.newLevel, 4);
  });

  test('a regional target language matches its short code', () async {
    final seen = await celebrated(
      userL2: LanguageModel(langCode: 'es-MX', displayName: 'Spanish'),
    );

    expect(seen.map((update) => update.language), ['es']);
  });

  test('nothing is celebrated with no target language', () async {
    expect(await celebrated(userL2: null), isEmpty);
  });

  test('nothing is celebrated without a subscription', () async {
    final seen = await celebrated(
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
      subscribed: false,
    );

    expect(seen, isEmpty);
  });
}
