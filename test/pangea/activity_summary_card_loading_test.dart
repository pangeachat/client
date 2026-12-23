import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_summary_card_loading.dart';

/// A summary card's waiting state says what the bot is doing, one line at a
/// time, over the card's outline (#9414).
void main() {
  Future<L10n> pump(
    WidgetTester tester, {
    ActivityMode mode = ActivityMode.roleplay,
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(body: ActivitySummaryCardLoading(mode: mode)),
      ),
    );
    // Two frames, not pumpAndSettle: the localization delegates resolve a
    // frame later, and the outline's shimmer never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return L10n.of(tester.element(find.byType(ActivitySummaryCardLoading)));
  }

  /// Moves to the next line and lets the old one fade out.
  Future<void> nextLine(WidgetTester tester) async {
    await tester.pump(ActivitySummaryCardLoading.lineDuration);
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the lines come up in order and the last one stays', (
    tester,
  ) async {
    final l10n = await pump(tester);
    expect(find.text(l10n.activitySummaryReadingChat), findsOneWidget);

    await nextLine(tester);
    expect(find.text(l10n.activitySummaryReadingChat), findsNothing);
    expect(find.text(l10n.activitySummaryCheckingGoals), findsOneWidget);

    await nextLine(tester);
    expect(find.text(l10n.activitySummaryWritingFeedback), findsOneWidget);

    // A long wait never starts the lines over.
    await tester.pump(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l10n.activitySummaryWritingFeedback), findsOneWidget);
    expect(find.text(l10n.activitySummaryReadingChat), findsNothing);
  });

  testWidgets('a discussion checks answers, since it has no goals', (
    tester,
  ) async {
    final l10n = await pump(tester, mode: ActivityMode.discussion);

    await nextLine(tester);
    expect(find.text(l10n.activitySummaryCheckingAnswers), findsOneWidget);
    expect(find.text(l10n.activitySummaryCheckingGoals), findsNothing);
  });

  testWidgets('the line is announced and the outline is not', (tester) async {
    final handle = tester.ensureSemantics();
    final l10n = await pump(tester);

    final line = tester.getSemantics(
      find.text(l10n.activitySummaryReadingChat),
    );
    expect(line.flagsCollection.isLiveRegion, isTrue);
    // The bars are decoration: the line is the only thing to read.
    expect(
      find.descendant(
        of: find.byType(ActivitySummaryCardLoading),
        matching: find.bySemanticsLabel(RegExp('.+')),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('with reduced motion the outline holds still', (tester) async {
    await pump(tester, reduceMotion: true);
    expect(tester.widget<Shimmer>(find.byType(Shimmer)).enabled, isFalse);

    await pump(tester);
    expect(tester.widget<Shimmer>(find.byType(Shimmer)).enabled, isTrue);
  });
}
