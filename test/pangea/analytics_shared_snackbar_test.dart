import 'package:flutter/material.dart';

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

  setUp(() async {
    client = await getTestClient();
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
                  return const SizedBox.expand();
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
