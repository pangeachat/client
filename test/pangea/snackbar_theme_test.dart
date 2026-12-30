import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'contrast_ratio.dart';
import 'snackbar_finders.dart';

/// #10017: every snackbar follows the app's snackbar theme, a raised card with
/// the primary border, so its text must take its colour from the theme rather
/// than assume the inverse surface Material draws by default. Errors keep their
/// own colours in the same shape.
void main() {
  const seed = Color(0xFF8560E0);

  /// A page under the app's own theme for [brightness], with a messenger of its
  /// own to show snackbars in, as the workspace has: the [MaterialApp]'s own
  /// messenger sits above a theme applied in its builder.
  Future<ScaffoldMessengerState> openPage(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(context, brightness, seed),
          child: child!,
        ),
        home: const ScaffoldMessenger(child: Scaffold(body: SizedBox.expand())),
      ),
    );
    return tester.state(find.byType(ScaffoldMessenger).last);
  }

  Future<void> showFully(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  ColorScheme colorsOf(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(Scaffold))).colorScheme;

  for (final brightness in Brightness.values) {
    group('$brightness', () {
      testWidgets('a plain snackbar is the raised card, its text readable', (
        tester,
      ) async {
        final messenger = await openPage(tester, brightness);
        messenger.showSnackBar(const SnackBar(content: Text('Copied')));
        await showFully(tester);

        final colors = colorsOf(tester);
        final surface = snackBarSurface(tester);
        expect(surface.color, colors.surfaceContainerHigh);
        expect(
          (surface.shape! as RoundedRectangleBorder).side.color,
          colors.primary,
        );
        expect(drawnColor(tester, find.text('Copied')), colors.onSurface);
        expect(
          contrastRatio(
            drawnColor(tester, find.text('Copied')),
            surface.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );
      });

      testWidgets('an error keeps its colours in the same shape', (
        tester,
      ) async {
        final messenger = await openPage(tester, brightness);
        messenger.showErrorSnackBar('Not sent');
        await showFully(tester);

        final colors = colorsOf(tester);
        final surface = snackBarSurface(tester);
        expect(surface.color, colors.errorContainer);
        final shape = surface.shape! as RoundedRectangleBorder;
        expect(shape.side.color, colors.error);
        expect(
          shape.borderRadius,
          (Theme.of(tester.element(find.byType(Scaffold))).snackBarTheme.shape!
                  as RoundedRectangleBorder)
              .borderRadius,
          reason: 'the same corners as every other snackbar',
        );
        expect(
          contrastRatio(
            drawnColor(tester, find.text('Not sent')),
            surface.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          inSnackBar(find.byIcon(Icons.close)),
          findsOneWidget,
          reason: 'an error stays until the learner closes it or it times out',
        );
      });
    });
  }
}
