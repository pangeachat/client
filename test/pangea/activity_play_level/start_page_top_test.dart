import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/pangea/common/widgets/content_creator_chip.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_rating_meter.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_sessions_start_view.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/widgets/activity_star_row.dart';
import 'start_page_harness.dart';

/// The start page's title and credit rows
/// (activity-start-page.instructions.md, "The top of the page").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  testWidgets('one menu holds share and focus, and each one works', (
    tester,
  ) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);
    expect(find.byIcon(Icons.share_outlined), findsNothing);
    expect(find.byIcon(Icons.my_location), findsNothing);

    await tester.tap(find.byTooltip(l10n.moreOptions));
    await h.settle(tester);
    await tester.tap(find.text(l10n.share));
    await h.settle(tester);
    expect(copied, hasLength(1));

    final focusRequests = MapCameraFocusRequests.notifier.value;
    await tester.tap(find.byTooltip(l10n.moreOptions));
    await h.settle(tester);
    await tester.tap(find.text(l10n.focusOnMap));
    await h.settle(tester);
    expect(MapCameraFocusRequests.notifier.value, focusRequests + 1);
  });

  testWidgets('level and players are left off, and the role cards carry no '
      'goals', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    final creditRow = find
        .ancestor(
          of: find.byType(ActivityRatingMeter),
          matching: find.byType(Row),
        )
        .first;
    for (final icon in [Icons.school_outlined, Icons.group_outlined]) {
      expect(
        find.descendant(of: creditRow, matching: find.byIcon(icon)),
        findsNothing,
      );
    }
    expect(find.text('Waiter'), findsOneWidget);
    expect(find.byType(ActivityStarRow), findsNothing);
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets('the title and credit rows are inset alike on both sides at '
        '$width wide', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await h.openStartPage(tester, twoSeatId);
      final page = tester.getRect(find.byType(ActivitySessionStartView));
      final close = tester.getCenter(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.close),
        ),
      );
      final menu = tester.getCenter(find.byIcon(Icons.more_vert));
      expect(page.right - menu.dx, close.dx - page.left);

      final credit = tester.getRect(find.byType(ContentCreatorChip));
      final rating = tester.getRect(find.byType(ActivityRatingMeter));
      expect(page.right - rating.right, credit.left - page.left);
    });
  }

  testWidgets('on a short page the role names show without scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 548);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await h.openStartPage(tester, twoSeatId);
    final scrollView = tester.getRect(find.byType(SingleChildScrollView).first);
    for (final role in ['Waiter', 'Customer']) {
      expect(
        tester.getRect(find.text(role)).bottom,
        lessThan(scrollView.bottom),
      );
    }
  });

  testWidgets('a launch link opened on a short page scrolls to the role names '
      'once they load', (tester) async {
    tester.view.physicalSize = const Size(375, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await h.openStartPage(tester, twoSeatId, launch: true);
    final scrollView = tester.getRect(find.byType(SingleChildScrollView).first);
    for (final role in ['Waiter', 'Customer']) {
      expect(
        tester.getRect(find.text(role)).bottom,
        lessThanOrEqualTo(scrollView.bottom),
      );
    }
  });

  testWidgets('the language chip shows only when it offers a switch', (
    tester,
  ) async {
    await h.openStartPage(tester, twoSeatId);
    final target = tester.widget<ContextLanguageSwitchTarget>(
      find.byType(ContextLanguageSwitchTarget),
    );
    final context = tester.element(find.byType(ContextLanguageSwitchTarget));
    expect(target.builder(context, true), isA<LanguageFlagChip>());
    expect(target.builder(context, false), isNot(isA<LanguageFlagChip>()));
  });
}
