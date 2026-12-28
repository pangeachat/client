import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:url_launcher/link.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/notifications/suggest_mobile_dialog.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';

/// #9684 — the web "get the app for notifications" dialog links to the app:
/// a computer gets a QR code plus both store badges, a phone browser gets
/// only its own store's badge.
void main() {
  const appStoreLabel = 'Download on the App Store';
  const googlePlayLabel = 'Get it on Google Play';

  setUpAll(() async {
    // The dialog's illustration is a CachedNetworkImage, whose cache manager
    // needs path_provider; stub the channel to a temp dir.
    final tempDir = await Directory.systemTemp.createTemp('suggest_mobile');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
  });

  Future<L10n> pumpDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: Center(child: SuggestMobileDialog())),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(SuggestMobileDialog)));
  }

  testWidgets(
    'a computer browser shows a QR code to the get-the-app link and both '
    'store badges, App Store first',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pumpDialog(tester);

      // The QR code takes the illustration's place.
      expect(find.byType(PrettyQrView), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.text('pangea.chat/app'), findsOneWidget);

      final appStore = find.bySemanticsLabel(appStoreLabel);
      final googlePlay = find.bySemanticsLabel(googlePlayLabel);
      // Name, focus and tap on one node. Its link role and URL come from
      // Link's web delegate, so they appear on web only.
      expect(
        tester.getSemantics(appStore),
        isSemantics(
          label: appStoreLabel,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      expect(
        tester.getSemantics(googlePlay),
        isSemantics(
          label: googlePlayLabel,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      // The name is set inside Link: on web Link's own node merges only what
      // is below it, and a name set around Link left the anchor with no name
      // (#10332).
      for (final label in [appStoreLabel, googlePlayLabel]) {
        expect(
          find.descendant(
            of: find.byType(Link),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.label == label,
            ),
          ),
          findsOneWidget,
        );
      }
      // Each badge opens its listing in a new tab, so a click leaves this tab
      // on Pangea Chat (#9702).
      final links = tester.widgetList<Link>(find.byType(Link));
      expect(links.map((link) => link.uri), [
        Uri.parse(AppConfig.iosAppStoreURL),
        Uri.parse(AppConfig.androidUpdateURL),
      ]);
      expect(links.map((link) => link.target), everyElement(LinkTarget.blank));
      // The same height, as Google asks, and each holds its width before its
      // artwork has loaded.
      expect(tester.getSize(appStore).height, 40);
      expect(tester.getSize(appStore).width, closeTo(119.66, 0.01));
      expect(tester.getSize(googlePlay).height, 40);
      expect(tester.getSize(googlePlay).width, closeTo(134.29, 0.01));
      expect(
        tester.getTopLeft(appStore).dx,
        lessThan(tester.getTopLeft(googlePlay).dx),
      );
      expect(find.text(l10n.suggestMobileSignInSameAccount), findsOneWidget);
      semantics.dispose();
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'an iPhone browser shows the illustration and only the App Store badge, without a QR code',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pumpDialog(tester);

      expect(find.bySemanticsLabel(appStoreLabel), findsOneWidget);
      expect(find.bySemanticsLabel(googlePlayLabel), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(find.byType(CachedNetworkImage), findsOneWidget);
      expect(find.text(l10n.suggestMobileSignInSameAccount), findsOneWidget);
      semantics.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'an Android browser shows the illustration and only the Google Play badge, without a QR code',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pumpDialog(tester);

      expect(find.bySemanticsLabel(googlePlayLabel), findsOneWidget);
      expect(find.bySemanticsLabel(appStoreLabel), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(find.byType(CachedNetworkImage), findsOneWidget);
      expect(find.text(l10n.suggestMobileSignInSameAccount), findsOneWidget);
      semantics.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  /// #10332 — the dialog as the app opens it: as a route the barrier cannot
  /// dismiss, over a page with controls of its own.
  group('opened over a page', () {
    const dialogStops = ['Close', appStoreLabel, googlePlayLabel, 'Got it!'];
    final behindFocusNode = FocusNode(debugLabel: 'behind');
    OkCancelResult? result;

    tearDownAll(behindFocusNode.dispose);

    Future<void> openDialog(WidgetTester tester) async {
      result = null;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () async =>
                        result = await showDialog<OkCancelResult>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => const SuggestMobileDialog(),
                        ),
                    child: const Text('open'),
                  ),
                  TextButton(
                    focusNode: behindFocusNode,
                    onPressed: () {},
                    child: const Text('behind'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(SuggestMobileDialog), findsOneWidget);
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    /// The name of the control the keyboard is on. An icon button is named
    /// by its tooltip.
    String focusedLabel(WidgetTester tester) {
      final focused = find.semantics
          .byPredicate(
            (node) => node.flagsCollection.isFocused == Tristate.isTrue,
          )
          .evaluate()
          .single;
      return focused.label.isEmpty ? focused.tooltip : focused.label;
    }

    testWidgets('the dialog is named by its title', (tester) async {
      final semantics = tester.ensureSemantics();
      await openDialog(tester);

      final dialog = find.semantics
          .byPredicate((node) => node.role == SemanticsRole.dialog)
          .evaluate()
          .single;
      // On one node with the role, which is the node the web engine labels.
      expect(dialog.label, 'Never miss a chat!');
      expect(dialog.flagsCollection.namesRoute, isTrue);
      // The name did not swallow the dialog's text.
      expect(find.text('Never miss a chat!'), findsOneWidget);
      expect(find.bySemanticsLabel(appStoreLabel), findsOneWidget);
      semantics.dispose();
    }, variant: TargetPlatformVariant.desktop());

    testWidgets(
      'Tab cycles Close, both store links and Got it!, and never the page',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await openDialog(tester);

        final stops = <String>[];
        for (var i = 0; i < dialogStops.length + 1; i++) {
          await press(tester, LogicalKeyboardKey.tab);
          stops.add(focusedLabel(tester));
        }
        expect(stops, [...dialogStops, dialogStops.first]);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('takes the keyboard back when the page behind claims it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await openDialog(tester);

      // As a page that is still loading does: a field that focuses itself,
      // or a panel that opens.
      behindFocusNode.requestFocus();
      await tester.pumpAndSettle();
      expect(behindFocusNode.hasPrimaryFocus, isFalse);

      await press(tester, LogicalKeyboardKey.tab);
      expect(dialogStops, contains(focusedLabel(tester)));

      // And it lets go when it closes.
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(SuggestMobileDialog), findsNothing);
      behindFocusNode.requestFocus();
      await tester.pumpAndSettle();
      expect(behindFocusNode.hasPrimaryFocus, isTrue);
      semantics.dispose();
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('leaves the keyboard with a route opened over it', (
      tester,
    ) async {
      await openDialog(tester);

      showDialog<void>(
        context: tester.element(find.byType(SuggestMobileDialog)),
        builder: (_) => AlertDialog(
          actions: [TextButton(onPressed: () {}, child: const Text('over'))],
        ),
      );
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.tab);

      expect(
        Focus.of(tester.element(find.text('over'))).hasPrimaryFocus,
        isTrue,
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('Escape closes it', (tester) async {
      await openDialog(tester);

      await press(tester, LogicalKeyboardKey.escape);

      expect(find.byType(SuggestMobileDialog), findsNothing);
      expect(result, OkCancelResult.cancel);
    }, variant: TargetPlatformVariant.desktop());
  });
}
