import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_device/device_settings.dart';
import 'package:fluffychat/routes/settings/settings_device/user_device_list_item.dart';
import '../fake_matrix.dart';
import '../get_test_client.dart';

/// Settings > Devices froze for an account with 3,550 devices, because it
/// built every row and sorted the whole list again for each one.
void main() {
  const ownId = 'GHTYAJCE';
  const otherCount = 3000;

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
  });

  setUp(() async {
    client = await getTestClient(deviceId: ownId);
    FakeMatrixApi.currentApi!.api['GET']!['/client/v3/devices'] = (_) => {
      'devices': [
        // Oldest first, so the page has to sort them.
        for (var i = otherCount - 1; i >= 0; i--)
          {
            'device_id': 'OTHER$i',
            'display_name': 'Other $i',
            'last_seen_ts': 1700000000000 - i * 60000,
          },
        {'device_id': ownId, 'display_name': 'Mine', 'last_seen_ts': 1},
      ],
    };
  });

  tearDown(() => client.dispose());

  /// The client's requests finish outside the test's fake clock.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue);
  }

  Future<void> pump(WidgetTester tester, {double width = 400}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: DevicesSettings(),
        ),
      ),
    );
    await pumpUntil(tester, () => find.text('Mine').evaluate().isNotEmpty);
  }

  for (final width in [400.0, 1000.0]) {
    testWidgets('builds only the rows on screen at width $width', (
      tester,
    ) async {
      await pump(tester, width: width);

      expect(find.text('Mine'), findsOneWidget);
      expect(
        find.byType(UserDeviceListItem, skipOffstage: false).evaluate().length,
        inInclusiveRange(5, 40),
      );
      // Most recently used first.
      expect(
        tester.getTopLeft(find.text('Other 0')).dy,
        lessThan(tester.getTopLeft(find.text('Other 1')).dy),
      );

      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      // The end is an estimate, high or low, until the last rows are laid out.
      while (position.pixels != position.maxScrollExtent) {
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
      }
      expect(find.text('Other ${otherCount - 1}'), findsOneWidget);
    });
  }

  testWidgets(
    'removes all other devices in batches after one sign-in confirmation',
    (tester) async {
      final batches = <List<String>>[];
      FakeMatrixApi.currentApi!.api['POST']!['/client/v3/delete_devices'] =
          (body) {
            final request = jsonDecode(body as String) as Map<String, dynamic>;
            if (request['auth'] == null) {
              return {
                'errcode': 'M_FORBIDDEN',
                'session': 'session',
                'flows': [
                  {
                    'stages': ['m.login.password'],
                  },
                ],
                'params': <String, dynamic>{},
              };
            }
            batches.add((request['devices'] as List).cast<String>());
            return <String, dynamic>{};
          };
      var confirmations = 0;
      final confirming = client.onUiaRequest.stream.listen((uia) {
        if (uia.state != UiaRequestState.waitForUser) return;
        confirmations++;
        uia.completeStage(
          AuthenticationPassword(
            session: uia.session,
            password: 'password',
            identifier: AuthenticationUserIdentifier(user: client.userID!),
          ),
        );
      });
      addTearDown(confirming.cancel);

      await pump(tester);
      final l10n = L10n.of(tester.element(find.byType(DevicesSettings)));
      await tester.tap(find.text(l10n.removeAllOtherDevices));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.remove));
      await pumpUntil(
        tester,
        () => batches.fold(0, (sum, b) => sum + b.length) >= otherCount,
      );
      // The dialog closes and the page loads the list again.
      await pumpUntil(tester, () => find.text('Mine').evaluate().isNotEmpty);

      expect(confirmations, 1);
      expect(
        batches.every(
          (b) => b.length <= DevicesSettingsController.removeBatchSize,
        ),
        isTrue,
      );
      final removed = batches.expand((b) => b).toList();
      expect(removed, hasLength(otherCount));
      expect(removed.toSet(), {for (var i = 0; i < otherCount; i++) 'OTHER$i'});
    },
  );
}
