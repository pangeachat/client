import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_level_enum.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_events.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/routes/chat/gain_points_animation.dart';
import 'package:fluffychat/routes/chat/growth_animation.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// #8613 — XP/growth celebrations are hosted in the Overlay nearest their
/// anchor, resolved from the anchor registry, never from the context of
/// whichever listener happened to hear the update. A listener in one panel
/// (an open chat) hears XP earned in another (the vocab page); an overlay
/// resolved from the listener's context lives in its nested Navigator, where
/// the other panel's anchor never paints.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const targetId = 'celebration_anchor_test';
  final nestedOverlayKey = GlobalKey(debugLabel: 'nested_overlay');

  setUp(() {
    // The registry is a global static; give every test a clean one.
    MatrixState.pAnyState = PangeaAnyState();
  });

  /// An app whose anchor lives inside its own nested [Overlay] — the shape of
  /// a workspace panel — so the test can tell the anchor's overlay apart from
  /// the root one.
  Future<void> pumpAnchoredApp(WidgetTester tester) async {
    final linkAndKey = MatrixState.pAnyState.layerLinkAndKey(targetId);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Overlay(
            key: nestedOverlayKey,
            initialEntries: [
              OverlayEntry(
                builder: (_) => Center(
                  child: CompositedTransformTarget(
                    link: linkAndKey.link,
                    child: SizedBox(key: linkAndKey.key, width: 24, height: 24),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('XP burst renders in the overlay nearest the anchor', (
    tester,
  ) async {
    await pumpAnchoredApp(tester);

    PointsGainedAnimation.show(targetId, 3);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(nestedOverlayKey),
        matching: find.byType(PointsGainedAnimation),
      ),
      findsOneWidget,
    );

    // Run the animation out so it closes its own overlay entry.
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump();
    expect(find.byType(PointsGainedAnimation), findsNothing);
  });

  testWidgets('growth animation renders in the overlay nearest the anchor', (
    tester,
  ) async {
    await pumpAnchoredApp(tester);

    GrowthAnimation.show(
      targetId,
      '${targetId}_growth',
      const Icon(Icons.eco, size: 24),
    );
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(nestedOverlayKey),
        matching: find.byType(GrowthAnimation),
      ),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pump();
    expect(find.byType(GrowthAnimation), findsNothing);
  });

  testWidgets('celebrations no-op when the anchor is not mounted', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));

    PointsGainedAnimation.show(targetId, 3);
    GrowthAnimation.show(
      targetId,
      '${targetId}_growth',
      const Icon(Icons.eco, size: 24),
    );
    await tester.pump();

    expect(find.byType(PointsGainedAnimation), findsNothing);
    expect(find.byType(GrowthAnimation), findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// The dispatcher shows both animations itself, so XP earned on any page
  /// animates: a page used to need its own listener, and one without it, such
  /// as a Can-Do's page, recorded the XP silently.
  group('XP recorded with no listener on the page', () {
    late _FakeAnalytics analytics;

    setUp(() => analytics = _FakeAnalytics());
    tearDown(() => analytics.updateDispatcher.dispose());

    Future<void> earn(int xp, {String? targetID = targetId}) =>
        analytics.updateDispatcher.sendLocalAnalyticsUpdate(
          AnalyticsUpdate([_use(xp)], targetID: targetID),
          'es',
        );

    testWidgets('bursts once on its target', (tester) async {
      await pumpAnchoredApp(tester);
      await earn(2);
      await tester.pump();
      expect(find.byType(PointsGainedAnimation), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
      expect(find.byType(PointsGainedAnimation), findsNothing);
    });

    testWidgets('shows the growth of the word', (tester) async {
      await pumpAnchoredApp(tester);
      analytics.levelsUp = true;
      await earn(2);
      await tester.pump();
      expect(find.byType(GrowthAnimation), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
    });

    testWidgets('shows nothing for 0 XP, no target or another account', (
      tester,
    ) async {
      await pumpAnchoredApp(tester);
      await earn(0);
      await earn(2, targetID: null);
      analytics.isActiveAccount = false;
      await earn(2);
      await tester.pump();
      expect(find.byType(PointsGainedAnimation), findsNothing);
    });

    testWidgets('waits for the frame that puts the target on screen', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final linkAndKey = MatrixState.pAnyState.layerLinkAndKey(targetId);
      final page = MaterialApp(
        home: Scaffold(
          body: CompositedTransformTarget(
            key: linkAndKey.key,
            link: linkAndKey.link,
            child: const SizedBox(width: 24, height: 24),
          ),
        ),
      );
      tester.binding.scheduleFrame();
      await earn(2);
      await tester.pumpWidget(page);
      await tester.pump();
      expect(find.byType(PointsGainedAnimation), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
    });

    testWidgets("bursts on a tutorial's own word, which blocks other "
        'overlays', (tester) async {
      await pumpAnchoredApp(tester);
      MatrixState.pAnyState.openOverlay(
        OverlayEntry(builder: (_) => const SizedBox.shrink()),
        nestedOverlayKey.currentContext!,
        rootOverlay: true,
        overlayKey: 'tutorial',
        canPop: false,
        blockOverlay: true,
      );
      await earn(2);
      await tester.pump();
      expect(find.byType(PointsGainedAnimation), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
      MatrixState.pAnyState.closeOverlay('tutorial');
    });
  });
}

OneConstructUse _use(int xp) => OneConstructUse(
  useType: ConstructUseTypeEnum.click,
  lemma: 'país',
  form: 'país',
  constructType: ConstructTypeEnum.vocab,
  category: 'NOUN',
  metadata: ConstructUseMetaData(roomId: null, timeStamp: DateTime(2026)),
  xp: xp,
);

/// Answers an update as the real service does, without a store.
class _FakeAnalytics implements AnalyticsDataService {
  bool levelsUp = false;

  @override
  bool isActiveAccount = true;

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  Future<List<AnalyticsUpdateEvent>> updateLocalAnalytics(
    AnalyticsUpdate update,
    String language,
  ) async => [
    XPGainedEvent.fromUses(update.addedConstructs, 0, update.targetID),
    if (levelsUp)
      ConstructLevelUpEvent(
        update.addedConstructs.first.identifier,
        ConstructLevelEnum.greens,
        update.targetID,
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
