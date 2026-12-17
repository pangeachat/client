import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/settings_page_enum.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'analytics_sharing_rooms.dart';
import 'get_test_client.dart';
import 'snackbar_finders.dart';

/// The snackbar that tells a learner, on joining a course, that its teachers
/// see their progress (#10143).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const message =
      'Your teachers in Chinese 101 can now see your learning progress.';
  final button = find.widgetWithText(OutlinedButton, 'Learning settings');

  late Client client;

  /// Taps that reached the page under the snackbar.
  late int pageTaps;

  setUp(() async {
    client = await getTestClient();
    pageTaps = 0;
  });

  tearDown(() async {
    await client.dispose();
  });

  /// Shows it under the app's own theme, on a page of the workspace or on one
  /// outside it, such as sign-up. [fromApp] sends it from the app's navigator,
  /// as an accepted invitation does, rather than from the page.
  Future<GoRouter> show(
    WidgetTester tester,
    Size screen, {
    bool inWorkspace = true,
    bool fromApp = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    addTearDown(tester.view.reset);

    late BuildContext context;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) {
            final page = Scaffold(
              body: Builder(
                builder: (value) {
                  context = value;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => pageTaps++,
                  );
                },
              ),
            );
            return inWorkspace
                ? ScaffoldMessenger(
                    key: WorkspaceShell.messengerKey,
                    child: page,
                  )
                : page;
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(
            context,
            Brightness.light,
            const Color(0xFF8560E0),
          ),
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final room = course(client, '!course:fakeServer.notExisting', []);
    room.setState(
      stateEvent(room, EventTypes.RoomName, {'name': 'Chinese 101'}),
    );
    showAnalyticsSharedSnackbar(
      fromApp ? router.routerDelegate.navigatorKey.currentContext! : context,
      room,
    );
    await tester.pumpAndSettle();
    return router;
  }

  for (final MapEntry(key: device, value: screen) in const {
    'a phone': Size(360, 806),
    'a computer': Size(1440, 900),
  }.entries) {
    group('on $device', () {
      testWidgets('the message spans the card, its button below it', (
        tester,
      ) async {
        await show(tester, screen);

        final card = tester.getSize(inSnackBar(find.byType(Material)).first);
        final text = inSnackBar(find.text(message));
        expect(
          tester
              .renderObject<RenderBox>(
                find.descendant(of: text, matching: find.byType(RichText)),
              )
              .constraints
              .maxWidth,
          // A SnackBarAction took 40% of the card from the message beside it.
          greaterThan(card.width * 0.75),
        );
        expect(
          tester.getTopLeft(button).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(text).dy),
        );
      });

      testWidgets('it stays until the learner closes it', (tester) async {
        await show(tester, screen);

        await tester.pump(const Duration(minutes: 5));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);

        await tester.tap(inSnackBar(find.byIcon(Icons.close)));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('its button closes it and opens Learning settings', (
        tester,
      ) async {
        final router = await show(tester, screen);

        await tester.tap(button);
        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
        expect(
          router.routeInformationProvider.value.uri.toString(),
          WorkspaceNav.openSettings(
            Uri.parse('/'),
            page: SettingsPageEnum.learning.name,
          ),
        );
      });
    });
  }

  // It stays until closed, so covering the menu would hide it until then.
  testWidgets('on a phone it leaves the bottom menu in sight and in use', (
    tester,
  ) async {
    const screen = Size(360, 806);
    // The strip an iPhone keeps for its home bar, which the menu sits above.
    const homeBar = 34.0;
    tester.view.padding = const FakeViewPadding(bottom: homeBar);
    tester.view.viewPadding = const FakeViewPadding(bottom: homeBar);
    await show(tester, screen);

    final menuTop = screen.height - homeBar - WorkspaceShell.phoneMenuReserve;
    final card = tester.getRect(inSnackBar(find.byType(Material)).first);
    expect(card.bottom, menuTop);

    await tester.tapAt(Offset(card.center.dx, menuTop + 20));
    expect(pageTaps, 1);
  });

  // Above the menu of a phone on its side it would hide the whole course.
  for (final MapEntry(key: device, value: screen) in const {
    'a phone on its side': Size(667, 320),
    'a computer': Size(1440, 900),
  }.entries) {
    testWidgets('on $device it sits at the bottom, as others do', (
      tester,
    ) async {
      await show(tester, screen);

      final card = tester.getRect(inSnackBar(find.byType(Material)).first);
      expect(card.bottom, greaterThan(screen.height - 20));
    });
  }

  // On web with the semantics tree on, a tap goes to the topmost node under it
  // that takes taps. There is no DOM here, so this checks the nodes.
  testWidgets('a tap on its message or its edges stays on it', (tester) async {
    await show(tester, const Size(360, 806));

    final cover = tester.getSemantics(
      inSnackBar(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.hitTestBehavior ==
                  ui.SemanticsHitTestBehavior.opaque,
        ),
      ),
    );
    var covered = cover.rect;
    for (SemanticsNode? node = cover; node != null; node = node.parent) {
      final transform = node.transform;
      if (transform != null) {
        covered = MatrixUtils.transformRect(transform, covered);
      }
    }
    expect(
      covered,
      tester.getRect(inSnackBar(find.byType(Material)).first),
      reason: 'it reaches the edges and no further',
    );
    expect(
      cover.parent!
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.inverseHitTest)
          .first,
      cover,
      reason: 'its buttons are above it, so they keep their taps',
    );
  });

  testWidgets('it shows in the workspace for a join made from outside it', (
    tester,
  ) async {
    await show(tester, const Size(360, 806), fromApp: true);

    expect(find.text(message), findsOneWidget);
  });

  testWidgets('it shows on a page outside the workspace', (tester) async {
    await show(tester, const Size(360, 806), inWorkspace: false, fromApp: true);

    expect(find.text(message), findsOneWidget);
  });

  testWidgets('a screen reader reads it out', (tester) async {
    await show(tester, const Size(360, 806));

    expect(tester.takeAnnouncements().map((a) => a.message), [message]);
  });
}
