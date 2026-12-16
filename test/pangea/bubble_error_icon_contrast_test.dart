import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'contrast_ratio.dart';

/// An error icon inside a message bubble has to show on every fill the bubble
/// takes (#10124).
void main() {
  for (final brightness in Brightness.values) {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        brightness: brightness,
        seedColor: const Color(0xFF8560E0),
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ),
    );
    final scheme = theme.colorScheme;

    for (final (name, fill) in [
      ("the user's own", scheme.primary),
      ("the user's failed", scheme.error),
      ("another person's", scheme.surfaceContainerHigh),
      if (brightness == Brightness.dark) ('an activity', scheme.onSecondary),
    ]) {
      test('error icon shows on $name ${brightness.name} bubble', () {
        expect(
          contrastRatio(theme.errorIconOnBubble(fill), fill),
          greaterThanOrEqualTo(minGraphicRatio),
        );
      });
    }
  }
}
