import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_ui_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/completed_analytics_practice_exercises_view.dart';
import 'package:fluffychat/routes/chat/gain_points_animation.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The finishing bonuses are earned as the session's last page comes up, and
/// their XP animation plays on that page's XP figure.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    // The page's avatar asks whether it shows the bot.
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    client = await getTestClient();
  });
  tearDownAll(() => client.dispose());

  testWidgets('the finished page has a place for the bonus animation', (
    tester,
  ) async {
    final controller = FakePangeaController(client: client);
    MatrixState.pangeaController = controller;
    const type = ConstructTypeEnum.vocab;

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: controller.matrixState,
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: CompletedAnalyticsPracticeExercisesView(
              session: AnalyticsPracticeSessionModel(
                type: type,
                practiceTargets: const [],
                userL1: 'en',
                userL2: 'es',
              ),
              earnedXp: null,
              launchSession: () {},
              levelProgress: Future.value(0),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    PointsGainedAnimation.show(
      AnalyticsPracticeUiController.earnedXpTargetId(type),
      4,
    );
    await tester.pump();
    expect(find.byType(PointsGainedAnimation), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump();

    // Lets the avatar's profile lookup time out, so no timer outlives the test.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
