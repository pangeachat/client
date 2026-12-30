import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/pangea/common/widgets/shrinkable_text.dart';
import 'package:fluffychat/routes/chat/input_bar.dart';
import 'package:fluffychat/routes/chat/pangea_chat_input_row.dart';
import '../contrast_ratio.dart';
import 'start_page_harness.dart';

/// The composer's placeholder is the only text that names the languages a
/// learner can type in, so it owes the text floor against the composer's own
/// fill in both modes (#10335). Measured on the real chat, in the app's
/// default scheme.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  for (final brightness in Brightness.values) {
    testWidgets('the placeholder reads on the ${brightness.name} composer', (
      tester,
    ) async {
      await h.mountSession(
        tester,
        PlayLevel.easy,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            brightness: brightness,
            seedColor: const Color(0xFF8560E0),
            dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
          ),
        ),
      );

      final hint = tester.widget<ShrinkableText>(
        find.descendant(
          of: find.byType(InputBar),
          matching: find.byType(ShrinkableText),
        ),
      );
      // The nearest painted Material round the composer row is its fill.
      final fill = tester
          .widgetList<Material>(
            find.ancestor(
              of: find.byType(PangeaChatInputRow),
              matching: find.byType(Material),
            ),
          )
          .firstWhere((m) => m.type == MaterialType.canvas && m.color != null)
          .color!;

      // As drawn: a translucent ink, such as the theme's disabled colour, is
      // only as dark as what shows through it.
      final ink = Color.alphaBlend(hint.style!.color!, fill);

      // Leave before judging: a failure with the chat still mounted hangs the
      // run on the chat's timers instead of reporting.
      await tester.pumpWidget(const SizedBox());
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));

      expect(
        contrastRatio(ink, fill),
        greaterThanOrEqualTo(minTextRatio),
        reason: '${brightness.name}: $ink on $fill',
      );
    });
  }
}
