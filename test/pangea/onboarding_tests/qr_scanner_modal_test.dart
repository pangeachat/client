import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/join_codes/qr_code_scan.dart';
import 'package:fluffychat/features/join_codes/qr_scanner_modal.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// #9518 — the real scanner sheet over onboarding, the last page under it, with
/// the plugin's iOS side faked.
void main() {
  // One channel per platform view id; the ids go up across the tests.
  final channels = [
    for (var i = 0; i < 10; i++)
      MethodChannel('net.touchcapture.qr.flutterqrplus/qrview_$i'),
  ];
  QrScanResult? result;

  Future<void> openScanner(WidgetTester tester) async {
    result = null;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    // QRView.swift makes its scanner in setDimensions, and answers 404 to a
    // camera call before that.
    var ready = false;
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setDimensions') ready = true;
        if (call.method == 'resumeCamera' && !ready) {
          throw PlatformException(code: '404');
        }
        return null;
      });
    }
    final router = GoRouter(
      initialLocation: '/onboarding',
      routes: [
        GoRoute(
          path: '/onboarding',
          builder: (_, _) => const Scaffold(body: Text('onboarding')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    showQrScanner(
      tester.element(find.text('onboarding')),
    ).then((r) => result = r);
    // The plugin sets its dimensions about 300 ms after the view exists.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(QrScannerModal), findsOneWidget);
  }

  void read(WidgetTester tester, String code) {
    for (final channel in channels) {
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onRecognizeQR', {'code': code, 'type': 'QR_CODE'}),
        ),
        (_) {},
      );
    }
  }

  final iOS = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets(
    'opens without an error and returns the code it reads',
    variant: iOS,
    (tester) async {
      await openScanner(tester);
      expect(tester.takeException(), isNull);

      read(tester, 'abc1234');
      await tester.pumpAndSettle();
      expect(result?.code, 'abc1234');
      expect(find.byType(QrScannerModal), findsNothing);
      expect(find.text('onboarding'), findsOneWidget);
    },
  );

  testWidgets(
    'a code read while the sheet closes leaves onboarding open',
    variant: iOS,
    (tester) async {
      await openScanner(tester);
      tester.takeException();

      await tester.tap(find.byIcon(Icons.close_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      read(tester, 'abc1234');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(result, isNull);
      expect(find.text('onboarding'), findsOneWidget);
    },
  );
}
