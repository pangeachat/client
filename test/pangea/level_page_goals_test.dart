import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/level/level_analytics_details_content.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}

  @override
  AnalyticsDataService get analyticsDataService =>
      (widget as _TestMatrix).analytics;
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
    required this.analytics,
  });

  final AnalyticsDataService analytics;

  @override
  MatrixState createState() => _TestMatrixState();
}

class _Analytics implements AnalyticsDataService {
  _Analytics(this.uses, this.goals);

  final List<OneConstructUse> uses;
  final List<GoalRecord> goals;

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  Future<DerivedAnalyticsDataModel> derivedData(String language) async =>
      DerivedAnalyticsDataModel();

  @override
  Future<List<OneConstructUse>> getUses(
    String language, {
    int? count,
    String? roomId,
    DateTime? since,
    List<ConstructUseTypeEnum>? types,
    bool filterCapped = true,
  }) async => uses.take(count ?? uses.length).toList();

  @override
  Future<List<GoalRecord>> getGoalRecords(String language) async => goals;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Controller extends FakePangeaController {
  _Controller({super.client, super.userL2});

  final _subscription = _Subscription();

  @override
  SubscriptionController get subscriptionController => _subscription;
}

class _Subscription implements SubscriptionController {
  @override
  final ValueNotifier<SubscriptionState> state = ValueNotifier(
    SubscriptionLoading(),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The Level page lists what the learner earned XP by, the goals they met
/// among the words they used, newest first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('level_page_goals');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    SharedPreferences.setMockInitialValues({});
    store = await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = _Controller(
      client: client,
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
  });

  tearDown(() => client.dispose());

  DateTime at(int minute) => DateTime.utc(2026, 12, 1, 12, minute);

  OneConstructUse word(String lemma, int minute) => OneConstructUse(
    useType: ConstructUseTypeEnum.wa,
    lemma: lemma,
    constructType: ConstructTypeEnum.vocab,
    category: 'verb',
    form: lemma,
    xp: 3,
    metadata: ConstructUseMetaData(roomId: '!r:x', timeStamp: at(minute)),
  );

  GoalRecord goal(String id, int minute, {required int xp}) =>
      GoalRecord(roomId: '!r:x', goalId: id, seenAt: at(minute), xp: xp);

  Future<void> pumpPage(
    WidgetTester tester, {
    required List<OneConstructUse> uses,
    required List<GoalRecord> goals,
  }) async {
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        analytics: _Analytics(uses, goals),
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: LevelAnalyticsDetailsContent(closeButton: SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a met goal is listed among the words, by when it was met', (
    tester,
  ) async {
    await pumpPage(
      tester,
      uses: [word('nuevo', 30), word('viejo', 10)],
      goals: [goal('g1', 5, xp: 50), goal('g2', 20, xp: 150)],
    );

    final rows = [
      find.textContaining('"nuevo"'),
      find.text('+150'),
      find.textContaining('"viejo"'),
      find.text('+50'),
    ];
    final tops = [for (final row in rows) tester.getTopLeft(row).dy];
    expect(tops, [...tops]..sort());
    expect(find.text('Goal met'), findsNWidgets(2));
    expect(find.byType(GoalDiamond), findsNWidgets(2));
  });

  testWidgets('the newest 100 are listed, words and goals together', (
    tester,
  ) async {
    await pumpPage(
      tester,
      uses: [for (var i = 0; i < 100; i++) word('w$i', 30)],
      goals: [goal('g1', 40, xp: 50), goal('g2', 5, xp: 100)],
    );

    final list = tester.widget<ListView>(find.byType(ListView));
    // The page's tip is the list's first child.
    expect(list.childrenDelegate.estimatedChildCount, 1 + 100);
    expect(find.text('+50'), findsOneWidget);
  });
}
