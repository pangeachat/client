import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/activity_suggestion_card.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'activity_session_fixtures.dart';

/// The line under an activity card's title (#9405): the activity's language
/// level in place of its mode, which only a discussion still names.
void main() {
  // The card's photo reads the CMS origin out of the environment.
  setUpAll(() => dotenv.testLoad(mergeWith: {}));

  Future<void> pumpCard(
    WidgetTester tester,
    ActivityPlanModel activity, {
    PlayLevel? playLevel,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ActivitySuggestionCard(
            activity: activity,
            width: 150.0,
            height: 225.0,
            playLevel: playLevel,
          ),
        ),
      ),
    );
    // The photo's placeholder animates, so the card never settles.
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Lets the photo's failed load run out its retry timer.
  Future<void> dropCard(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('a roleplay shows its level and role count, not its mode', (
    tester,
  ) async {
    await pumpCard(
      tester,
      twoRoleActivityPlan(cefrLevel: LanguageLevelTypeEnum.b2),
    );

    expect(find.text('B2'), findsOneWidget);
    expect(find.byIcon(Icons.school_outlined), findsOneWidget);
    expect(find.byIcon(ActivityMode.roleplay.icon), findsNothing);
    expect(find.text('2'), findsOneWidget);

    await dropCard(tester);
  });

  testWidgets('the level below A1 reads Pre-A1, not its stored code', (
    tester,
  ) async {
    await pumpCard(
      tester,
      twoRoleActivityPlan(cefrLevel: LanguageLevelTypeEnum.preA1),
    );

    expect(find.text('Pre-A1'), findsOneWidget);

    await dropCard(tester);
  });

  testWidgets('a discussion is named after its level', (tester) async {
    await pumpCard(
      tester,
      discussionActivityPlan(cefrLevel: LanguageLevelTypeEnum.b1),
    );

    expect(find.text('B1 · Discussion'), findsOneWidget);
    expect(find.byIcon(Icons.school_outlined), findsOneWidget);

    await dropCard(tester);
  });

  testWidgets('a screen reader hears what the level is', (tester) async {
    final semantics = tester.ensureSemantics();

    await pumpCard(tester, twoRoleActivityPlan(), playLevel: PlayLevel.hard);
    expect(
      find.bySemanticsLabel(RegExp('CEFR level: A1, Hard')),
      findsOneWidget,
    );

    semantics.dispose();
    await dropCard(tester);
  });
}
