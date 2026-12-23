import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/pick_cefr_level_step_view.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/pro_gift_step_view.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'seed_language_store.dart';

class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}

/// A resumed run decides its closing page from the subscription status, which
/// is often still loading when the run opens. A student given Pro who reloads
/// on their last page gets the notice once the status loads, not the page the
/// loading status gave (client#10170).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await seedLanguageStore();
    final tempDir = await Directory.systemTemp.createTemp('resumed_gift_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('svg_cache');

    client = await getTestClient();
    client.accountData[PangeaEventTypes.onboardingProgress] = BasicEvent(
      type: PangeaEventTypes.onboardingProgress,
      content: {'started': true, 'profile_saved': true, 'level_saved': true},
    );
    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: {
        UserConstants.userSettings: {
          UserConstants.selfIdentifiedRole: 'student',
          'target_language': 'es',
          'source_language': 'en',
          UserConstants.cefrLevel: 'B1',
        },
      },
    );
    MatrixState.pangeaController = PangeaController(
      matrixState: _FakeMatrixState(client),
    );
  });

  tearDownAll(() => client.dispose());

  testWidgets('the notice replaces the page a loading status gave', (
    tester,
  ) async {
    final subscription =
        MatrixState.pangeaController.subscriptionController.state;
    subscription.value = SubscriptionLoading();

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: ChangeNotifierProvider(
          create: (_) => LocaleProvider(),
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const Onboarding(),
          ),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(find.byType(PickCefrLevelStepView), findsOneWidget);
    expect(find.byType(ProGiftStepView), findsNothing);

    subscription.value = SubscriptionActive(
      SubscriptionStatusResponse.fromJson({
        'access_level': 'full',
        'entitlements': [
          {
            'entitlementRef': 'seat:1',
            'type': 'seat',
            'status': 'active',
            'ends_at': DateTime.now()
                .add(const Duration(days: 30))
                .toIso8601String(),
          },
        ],
        'trial_eligible': false,
        'trial_claimed': false,
      }),
    );
    await tester.pump();
    await tester.pump(Duration.zero);

    expect(find.byType(ProGiftStepView), findsOneWidget);
    expect(find.text('A gift from your teacher'), findsOneWidget);

    // Lets the confetti and the account line's email lookup finish.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a level picked before the status loads is kept, and the run '
      'stays on the level page so Next can save it', (tester) async {
    final subscription =
        MatrixState.pangeaController.subscriptionController.state;
    subscription.value = SubscriptionLoading();

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: ChangeNotifierProvider(
          create: (_) => LocaleProvider(),
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const Onboarding(),
          ),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(find.byType(PickCefrLevelStepView), findsOneWidget);

    final step = tester
        .widget<PickCefrLevelStepView>(find.byType(PickCefrLevelStepView))
        .step;
    step.selectCefrLevel(LanguageLevelTypeEnum.a1);
    subscription.value = SubscriptionActive(
      SubscriptionStatusResponse.fromJson({
        'access_level': 'full',
        'entitlements': [
          {
            'entitlementRef': 'seat:1',
            'type': 'seat',
            'status': 'active',
            'ends_at': DateTime.now()
                .add(const Duration(days: 30))
                .toIso8601String(),
          },
        ],
        'trial_eligible': false,
        'trial_claimed': false,
      }),
    );
    await tester.pump();
    await tester.pump(Duration.zero);

    expect(find.byType(PickCefrLevelStepView), findsOneWidget);
    expect(find.byType(ProGiftStepView), findsNothing);
    expect(step.state.languageLevel, LanguageLevelTypeEnum.a1);

    // Lets the account line's email lookup finish.
    await tester.pump(const Duration(milliseconds: 600));
  });
}
