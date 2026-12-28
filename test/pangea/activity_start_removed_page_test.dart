import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'activity_play_level/start_page_harness.dart';

/// Reports a read of the map's sessions as it is built: while the widget it
/// replaces has been taken out of the tree and is not yet disposed.
class _ReadLandsOnBuild extends StatefulWidget {
  const _ReadLandsOnBuild();

  @override
  State<_ReadLandsOnBuild> createState() => _ReadLandsOnBuildState();
}

class _ReadLandsOnBuildState extends State<_ReadLandsOnBuild> {
  @override
  void initState() {
    super.initState();
    DiscoveredSessionsCache.instance.updateActivity(twoSeatId, const {});
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Holds the page under one key and moves it in the tree when [moved] flips,
/// as a chat panel is moved between slots.
class _MovablePage extends StatelessWidget {
  const _MovablePage({required this.moved, required this.page});

  final ValueNotifier<bool> moved;
  final Widget page;

  static final _pageKey = GlobalKey();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: moved,
    builder: (context, moved, _) {
      final keyed = KeyedSubtree(key: _pageKey, child: page);
      return moved ? Padding(padding: EdgeInsets.zero, child: keyed) : keyed;
    },
  );
}

void main() {
  final harness = StartPageHarness();

  setUpAll(harness.setUpAll);
  setUp(harness.setUp);
  tearDown(harness.tearDown);

  testWidgets(
    'a read of the map\'s sessions that lands while the start page is being '
    'removed is not an error (CLIENT-FCF)',
    (tester) async {
      await harness.openStartPage(tester, twoSeatId);
      expect(find.byType(ActivitySessionStartPage), findsOneWidget);

      await tester.pumpWidget(const _ReadLandsOnBuild());

      expect(tester.takeException(), isNull);
      expect(find.byType(ActivitySessionStartPage), findsNothing);
    },
  );

  testWidgets('a start page moved in the tree still hears a read of the map\'s '
      'sessions', (tester) async {
    final moved = ValueNotifier(false);
    addTearDown(moved.dispose);
    await harness.openStartPage(
      tester,
      twoSeatId,
      wrap: (page) => _MovablePage(moved: moved, page: page),
    );
    final state = tester.state(find.byType(ActivitySessionStartPage));

    moved.value = true;
    await tester.pump();
    expect(tester.state(find.byType(ActivitySessionStartPage)), same(state));

    DiscoveredSessionsCache.instance.updateActivity(twoSeatId, const {});

    expect(tester.takeException(), isNull);
    expect(tester.element(find.byType(ActivitySessionStartPage)).dirty, isTrue);
    await tester.pump();
  });
}
