import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_forward_button.dart';

/// A failed save while the device is offline says so and what to do; any
/// other failure keeps its own message. See `onboarding.instructions.md`
/// § What onboarding reads and saves.
void main() {
  final status = ConnectionStatusController.instance.status;
  tearDown(() => status.value = ConnectionStatus.connected);

  Future<void> pumpWithError(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: OnboardingForwardButton(
            onPressed: () {},
            label: 'Next',
            error: Exception('save failed'),
          ),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  const offline = "You're offline.";

  testWidgets('offline, the error says so', (tester) async {
    status.value = ConnectionStatus.offline;
    await pumpWithError(tester);
    expect(find.textContaining(offline, findRichText: true), findsOneWidget);
  });

  testWidgets('online, the error keeps its own message', (tester) async {
    status.value = ConnectionStatus.connected;
    await pumpWithError(tester);
    expect(find.textContaining(offline, findRichText: true), findsNothing);
    expect(
      find.textContaining('something went wrong', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('at the largest text on a phone, a label that wraps is whole, '
      'and the button keeps its height while loading', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 3.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    const label = 'Claim your trial';
    Future<void> pumpButton({required bool loading}) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16.0),
            child: OnboardingForwardButton(
              onPressed: () {},
              label: label,
              loading: loading,
            ),
          ),
        ),
      ),
    );

    await pumpButton(loading: false);
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    final lineHeight = paragraph.getMaxIntrinsicHeight(double.infinity);
    // It wraps here, and is laid out as tall as its lines need.
    expect(paragraph.size.height, greaterThan(lineHeight * 1.5));
    expect(
      paragraph.size.height,
      greaterThanOrEqualTo(
        paragraph.getMaxIntrinsicHeight(paragraph.size.width) - 0.5,
      ),
    );
    final height = tester.getSize(find.byType(ElevatedButton)).height;
    // At this size the button drops its own padding around the label.
    expect(height, greaterThanOrEqualTo(paragraph.size.height));

    await pumpButton(loading: true);
    // The progress bar never settles.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getSize(find.byType(ElevatedButton)).height, height);
  });
}
