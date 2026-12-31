import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/subscription/enums/subscription_access_level_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_paywall_status_enum.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/subscription/widgets/paywall_card.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_play_level/start_page_harness.dart';
import '../audio_players_stub.dart';

/// The real controller of a learner with no subscription, on a device whose
/// app store country is not known to allow a purchase prompt. A country
/// outside the US resolves to the same tier (storefront_gate_test).
SubscriptionController unsubscribedOn(TargetPlatform platform) {
  debugDefaultTargetPlatformOverride = platform;
  try {
    return SubscriptionController()
      ..state.value = const SubscriptionInactive(
        SubscriptionStatusResponse(
          accessLevel: SubscriptionAccessLevel.none,
          entitlements: [],
        ),
      );
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// Send in a real chat for an unsubscribed learner who has never dismissed the
/// paywall. Where a purchase prompt may not appear, nothing can be dismissed,
/// so Send must send; where it may, the first Send shows it and the next sends.
///
/// One case per file: a process gets one request through each of the app's
/// shared network repos (see chat_assistance_cases.dart).
void defineUnsubscribedSendTest(
  TargetPlatform platform, {
  required bool showsPaywall,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(() async {
    await h.setUpAll();
    await GetStorage.init('subscription_storage');
  });
  setUp(h.setUp);
  tearDown(h.tearDown);

  testWidgets('Send ${showsPaywall ? 'shows the paywall' : 'sends'} on '
      '${platform.name}', (tester) async {
    AudioPlayersStub.install();
    await http.runWithClient(() async {
      final subscription = unsubscribedOn(platform);
      await h.mountSession(tester, null, subscription: subscription);
      // The message box reads this one, to underline the text and to answer a
      // tap with the paywall.
      expect(
        subscription.paywallStatus,
        showsPaywall
            ? SubscriptionPaywallStatus.shouldShowPaywall
            : SubscriptionPaywallStatus.dimissedPaywall,
      );
      final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
      const text = 'hola';

      chat.choreographer.textController.text = text;
      await tester.pump();
      Future<void> tapSend() async {
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.send_outlined),
            )
            .onPressed!();
        for (var i = 0; i < 100 && h.api.sentTexts.isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }
      }

      await tapSend();
      if (showsPaywall) {
        expect(h.api.sentTexts, isEmpty);
        expect(find.byType(PaywallCard), findsOneWidget);
        MatrixState.pAnyState.closeOverlay();
        await h.settle(tester);
        await tapSend();
      }
      expect(h.api.sentTexts, [text]);
      expect(find.byType(PaywallCard), findsNothing);

      // Answered by the stub, disposing a player would never finish.
      AudioPlayersStub.uninstall();
      await tester.pumpWidget(const SizedBox());
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));
    }, () => MockClient((_) async => http.Response('{}', 400)));
  });
}
