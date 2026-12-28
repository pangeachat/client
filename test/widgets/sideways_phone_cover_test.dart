import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/sideways_phone_cover.dart';

void main() {
  group('isSidewaysPhone', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    void check(
      String what,
      Size window, {
      Size? screen,
      TargetPlatform platform = TargetPlatform.iOS,
      required bool covered,
    }) => test('$what: ${covered ? 'covered' : 'not covered'}', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        SidewaysPhoneCover.isSidewaysPhone(
          window: window,
          screen: screen ?? window,
        ),
        covered,
      );
    });

    check('small phone sideways', const Size(667, 320), covered: true);
    check(
      'iPhone Safari sideways, screen reported upright',
      const Size(932, 340),
      screen: const Size(430, 932),
      covered: true,
    );
    check(
      'Android phone sideways',
      const Size(915, 360),
      platform: TargetPlatform.android,
      covered: true,
    );
    check('phone upright', const Size(375, 667), covered: false);
    check(
      'upright phone with its window cut short by the keyboard',
      const Size(360, 300),
      screen: const Size(360, 740),
      platform: TargetPlatform.android,
      covered: false,
    );
    check('tablet sideways', const Size(1133, 744), covered: false);
    check('tablet upright', const Size(744, 1133), covered: false);
    check(
      'short split-screen window on a tablet',
      const Size(800, 500),
      screen: const Size(800, 1280),
      platform: TargetPlatform.android,
      covered: false,
    );
    check(
      'foldable opened after launch, screen still reported folded',
      const Size(840, 700),
      screen: const Size(380, 840),
      platform: TargetPlatform.android,
      covered: false,
    );
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      check(
        'short browser window on ${platform.name}',
        const Size(667, 320),
        screen: const Size(1440, 900),
        platform: platform,
        covered: false,
      );
      check(
        'small ${platform.name} screen',
        const Size(1024, 560),
        platform: platform,
        covered: false,
      );
    }
  });

  const upright = Size(375, 667);
  const sideways = Size(667, 375);

  void hold(WidgetTester tester, Size size) {
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    tester.view.display.devicePixelRatio = 2;
    tester.view.display.size = size * 2;
  }

  testWidgets('covers the app without restarting it, and goes when upright', (
    tester,
  ) async {
    hold(tester, upright);
    var taps = 0;
    final appKey = GlobalKey<_RunningAppState>();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => SidewaysPhoneCover(child: child!),
        home: _RunningApp(key: appKey, onTap: () => taps++),
      ),
    );
    await tester.pumpAndSettle();
    final message = find.text('Turn your phone upright to use Pangea Chat');
    final running = appKey.currentState;
    expect(message, findsNothing);

    hold(tester, sideways);
    await tester.pumpAndSettle();
    expect(message, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tapAt(sideways.center(Offset.zero));
    expect(taps, 0, reason: 'taps must not reach the hidden page');
    expect(appKey.currentState, same(running));

    hold(tester, upright);
    await tester.pumpAndSettle();
    expect(message, findsNothing);
    expect(appKey.currentState, same(running));
    await tester.tapAt(upright.center(Offset.zero));
    expect(taps, 1);
  });

  group('the page underneath', () {
    late Size laidOut;
    late Size reported;

    Future<void> pumpPage(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => SidewaysPhoneCover(child: child!),
          home: LayoutBuilder(
            builder: (context, constraints) {
              laidOut = constraints.biggest;
              reported = MediaQuery.sizeOf(context);
              // Like the course page, starts again when its size changes.
              return ListView(
                key: ValueKey(laidOut),
                children: const [SizedBox(height: 3000)],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double offset(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ListView, skipOffstage: false),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;

    testWidgets('keeps its upright size and its place', (tester) async {
      hold(tester, upright);
      await pumpPage(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      final place = offset(tester);
      expect(place, greaterThan(0));

      hold(tester, sideways);
      await tester.pumpAndSettle();
      expect(laidOut, upright);
      expect(reported, upright);
      expect(offset(tester), place);

      hold(tester, upright);
      await tester.pumpAndSettle();
      expect(offset(tester), place);
    });

    testWidgets('opened sideways, takes the upright size once upright', (
      tester,
    ) async {
      hold(tester, sideways);
      await pumpPage(tester);
      expect(laidOut, sideways);

      hold(tester, upright);
      await tester.pumpAndSettle();
      expect(laidOut, upright);
      expect(reported, upright);
    });

    testWidgets('still follows the window on a tablet', (tester) async {
      hold(tester, const Size(744, 1133));
      await pumpPage(tester);
      hold(tester, const Size(1133, 744));
      await tester.pumpAndSettle();
      expect(laidOut, const Size(1133, 744));
      expect(reported, const Size(1133, 744));
    });
  });
}

/// Stands in for a page with something running, such as a call.
class _RunningApp extends StatefulWidget {
  final VoidCallback onTap;

  const _RunningApp({required this.onTap, super.key});

  @override
  State<_RunningApp> createState() => _RunningAppState();
}

class _RunningAppState extends State<_RunningApp> {
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: widget.onTap,
    child: const ColoredBox(color: Colors.white),
  );
}
