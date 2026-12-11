import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_header.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/user_type_step_view.dart';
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

/// Every onboarding page names the signed-in account and offers a way out of
/// it, above the page's own content, since the teacher dashboard can sign a
/// browser in without the person choosing the account (client#10026). The
/// line itself is tested in onboarding_account_line_test.dart. See
/// `onboarding.instructions.md`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    await seedLanguageStore();

    // The language tiles read their flags through a GetStorage cache, which
    // needs path_provider.
    final tempDir = await Directory.systemTemp.createTemp(
      'onboarding_page_test',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('svg_cache');

    client = await getTestClient();
    // A learner whose earlier run stopped after the profile: onboarding opens
    // on the role page, which loads no images from the server.
    client.accountData[PangeaEventTypes.onboardingProgress] = BasicEvent(
      type: PangeaEventTypes.onboardingProgress,
      content: {'started': true, 'profile_saved': true},
    );
    MatrixState.pangeaController = PangeaController(
      matrixState: _FakeMatrixState(client),
    );
  });

  tearDownAll(() => client.dispose());

  Future<void> openOnboarding(WidgetTester tester) async {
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
    // The localizations load before the page is built.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  testWidgets('names the account under the header, above the page', (
    tester,
  ) async {
    await openOnboarding(tester);

    final page = find.byType(UserTypeStepView);
    final line = find.byType(OnboardingAccountLine);
    expect(page, findsOneWidget);
    expect(line, findsOneWidget);
    expect(tester.widget<OnboardingAccountLine>(line).client, client);
    expect(
      tester.getRect(line).top,
      greaterThanOrEqualTo(
        tester.getRect(find.byType(OnboardingHeader)).bottom,
      ),
    );
    expect(
      tester.getRect(line).bottom,
      lessThanOrEqualTo(tester.getRect(page).top),
    );

    // Lets the line's email lookup, on the fake server, finish.
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('a screen reader hears the role page named for what it asks', (
    tester,
  ) async {
    await openOnboarding(tester);

    final l10n = L10n.of(tester.element(find.byType(UserTypeStepView)));
    expect(
      find.bySemanticsLabel(l10n.pageLabel(l10n.userRole)),
      findsOneWidget,
    );

    // Lets the line's email lookup, on the fake server, finish.
    await tester.pump(const Duration(milliseconds: 600));
  });
}
