import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/free_trial_step_view.dart';
import '../get_test_client.dart';

/// The trial page puts "No credit card required" at the top, above the Pro
/// features, so nobody reads the trial as asking for payment. See
/// `onboarding.instructions.md` § The experience.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    client = await getTestClient();
    // The star background is a CachedNetworkImage, whose cache manager needs
    // path_provider; stub the channel to a temp dir.
    final tempDir = Directory.systemTemp.createTempSync('free_trial_step');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  tearDownAll(() => client.dispose());

  testWidgets('no credit card required sits above the Pro features', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: FreeTrialStepView(client: client, forward: () {}),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);

    final noCard = find.text('No credit card required.');
    expect(noCard, findsOneWidget);
    expect(
      tester.getTopLeft(noCard).dy,
      lessThan(tester.getTopLeft(find.byType(ProFeaturesCard)).dy),
    );
    // The signed-in account shows under the bar, as on every set-up page.
    expect(find.byType(OnboardingAccountLine), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(OnboardingAccountLine)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
    );
    // The account line's email lookup, on the fake server, finishes.
    await tester.pump(const Duration(milliseconds: 10));
  });
}
