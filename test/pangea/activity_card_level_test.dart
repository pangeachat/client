import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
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
    double width = 150.0,
    double height = 225.0,
    double? fontSize,
    double? fontSizeSmall,
    double? iconSize,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ActivitySuggestionCard(
            activity: activity,
            width: width,
            height: height,
            fontSize: fontSize,
            fontSizeSmall: fontSizeSmall,
            iconSize: iconSize,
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

  // The course page's phone row draws the card 120 wide and asks for 8px
  // labels, which nobody could read: the level and the participant count
  // never go below the theme's smallest label, their icons with them.
  group('the level and participant count on a card drawn small', () {
    Future<void> pumpSmall(WidgetTester tester) => pumpCard(
      tester,
      twoRoleActivityPlan(cefrLevel: LanguageLevelTypeEnum.b2),
      width: 120.0,
      fontSize: 12.0,
      fontSizeSmall: 8.0,
      iconSize: 8.0,
    );

    testWidgets('are at least the smallest label size, icons included, and '
        'the title keeps its own size', (tester) async {
      await pumpSmall(tester);
      final context = tester.element(find.byType(ActivitySuggestionCard));
      final smallest = Theme.of(context).textTheme.labelSmall!.fontSize!;
      expect(smallest, ActivitySuggestionCard.minLabelFontSize);

      for (final label in ['B2', '2']) {
        expect(
          tester.widget<Text>(find.text(label)).style!.fontSize,
          greaterThanOrEqualTo(smallest),
          reason: label,
        );
      }
      for (final icon in [Icons.school_outlined, Icons.group_outlined]) {
        expect(
          tester.getSize(find.byIcon(icon)).shortestSide,
          greaterThanOrEqualTo(smallest),
          reason: '$icon',
        );
      }
      expect(
        tester
            .widget<TranslatingTitle>(find.byType(TranslatingTitle))
            .style!
            .fontSize,
        12.0,
      );
      await dropCard(tester);
    });

    testWidgets('a card that asks for larger labels keeps them', (
      tester,
    ) async {
      await pumpCard(
        tester,
        twoRoleActivityPlan(cefrLevel: LanguageLevelTypeEnum.b2),
        fontSizeSmall: 14.0,
        iconSize: 16.0,
      );
      expect(tester.widget<Text>(find.text('B2')).style!.fontSize, 14.0);
      expect(
        tester.getSize(find.byIcon(Icons.school_outlined)),
        const Size.square(16.0),
      );
      await dropCard(tester);
    });

    for (final textScale in [1.0, 2.0, 3.0]) {
      testWidgets('fit on one line inside the card at ${textScale}x text', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpSmall(tester);
        expect(tester.takeException(), isNull);

        final card = tester.getRect(find.byType(ActivitySuggestionCard));
        final level = tester.getRect(find.text('B2'));
        final count = tester.getRect(find.text('2'));
        // One line: the two overlap vertically, level first.
        expect(level.right, lessThanOrEqualTo(count.left));
        expect(level.center.dy, moreOrLessEquals(count.center.dy, epsilon: 1));
        for (final rect in [level, count]) {
          expect(rect.left, greaterThanOrEqualTo(card.left));
          expect(rect.right, lessThanOrEqualTo(card.right));
          expect(rect.bottom, lessThanOrEqualTo(card.bottom));
        }
        await dropCard(tester);
      });
    }
  });
}
