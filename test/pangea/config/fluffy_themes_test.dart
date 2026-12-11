import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import '../contrast_ratio.dart';

void main() {
  const seed = Color(0xFF8560E0);

  Future<ThemeData> builtTheme(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    late ThemeData theme;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Theme(
            data: FluffyThemes.buildTheme(context, brightness, seed),
            child: Builder(
              builder: (inner) {
                theme = Theme.of(inner);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return theme;
  }

  testWidgets('the scheme keeps the seed chroma (fidelity variant)', (
    tester,
  ) async {
    final theme = await builtTheme(tester, Brightness.light);
    final fidelity = ColorScheme.fromSeed(
      seedColor: seed,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    expect(theme.colorScheme.primary, fidelity.primary);
    expect(theme.colorScheme.primaryContainer, fidelity.primaryContainer);
  });

  testWidgets('the theme carries the brand roles for its brightness', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final theme = await builtTheme(tester, brightness);
      final expected = PangeaColors.of(brightness);
      expect(theme.extension<PangeaColors>(), isNotNull);
      expect(theme.pangea.gold, expected.gold);
      expect(theme.pangea.goldFixedDim, expected.goldFixedDim);
    }
  });

  // #10017: Material's default snackbar is the inverse surface, light in dark
  // mode, which clashed with the cards it shows under. The theme makes it a
  // raised card with the word card's primary border instead.
  testWidgets('a snackbar is a raised card with the primary border', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final theme = await builtTheme(tester, brightness);
      final colors = theme.colorScheme;
      final snackBar = theme.snackBarTheme;
      final fill = snackBar.backgroundColor!;
      final shape = snackBar.shape! as RoundedRectangleBorder;

      expect(fill, colors.surfaceContainerHigh, reason: '$brightness');
      expect(shape.side.color, colors.primary, reason: '$brightness');
      expect(shape.side.width, 2, reason: '$brightness');
      expect(
        contrastRatio(snackBar.contentTextStyle!.color!, fill),
        greaterThanOrEqualTo(4.5),
        reason: '$brightness: the text reads on the fill',
      );
      expect(
        contrastRatio(snackBar.closeIconColor!, fill),
        greaterThanOrEqualTo(minGraphicRatio),
        reason: '$brightness: the close icon reads on the fill',
      );
      expect(
        contrastRatio(snackBar.actionTextColor!, fill),
        greaterThanOrEqualTo(4.5),
        reason: '$brightness: an action reads on the fill',
      );
      // A tapped action disables itself while the bar closes. Disabled text
      // is exempt from the contrast minimums, but Material's default
      // (inversePrimary) all but vanishes on this fill.
      expect(
        contrastRatio(
          Color.alphaBlend(snackBar.disabledActionTextColor!, fill),
          fill,
        ),
        greaterThan(contrastRatio(colors.inversePrimary, fill) + 0.5),
        reason: '$brightness: a disabled action stays visible',
      );
      expect(
        contrastRatio(shape.side.color, colors.surface),
        greaterThanOrEqualTo(minGraphicRatio),
        reason: '$brightness: the border marks the bar off the page',
      );
    }
  });

  testWidgets('snackbar text keeps the body font, size and spacing', (
    tester,
  ) async {
    // A component theme is not localized like ThemeData.textTheme, so a
    // contentTextStyle carrying only a colour would replace the default
    // snackbar text's font and size rather than recolour it.
    for (final brightness in Brightness.values) {
      final theme = await builtTheme(tester, brightness);
      final text = theme.snackBarTheme.contentTextStyle!;
      final body = theme.textTheme.bodyMedium!;
      expect(text.fontFamily, body.fontFamily, reason: '$brightness');
      expect(text.fontSize, body.fontSize, reason: '$brightness');
      expect(text.height, body.height, reason: '$brightness');
      expect(text.letterSpacing, body.letterSpacing, reason: '$brightness');
    }
  });
}
