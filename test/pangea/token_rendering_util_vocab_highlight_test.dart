import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/routes/chat/events/tokens/highlight_style.dart';
import 'package:fluffychat/routes/chat/events/tokens/token_rendering_util.dart';

/// Coverage for the shared target-vocab gold wrapping used by BOTH the
/// typed-message renderer (`html_message.dart`) and the STT transcript
/// renderer (`stt_transcript_tokens.dart`), so spoken target vocab highlights
/// the same way typed target vocab does (issue #7659). Which tokens get it is
/// `ActivityVocabMatcher`'s call (activity_vocab_matcher_test.dart). The
/// widgets themselves render tokens through `TokensUtil.getNewTokens`, which
/// reads a process-global `MatrixState` singleton not available under
/// `flutter test` (see stt_transcript_tokens_test.dart) — so the reusable
/// logic is verified here, and the end-to-end render stays in the issue's
/// TO TEST steps.
void main() {
  group('TokenRenderingUtil.vocabHighlight', () {
    testWidgets('returns the child unchanged when highlight is false', (
      tester,
    ) async {
      const child = Text('hola');
      final result = TokenRenderingUtil.vocabHighlight(
        highlight: false,
        child: child,
      );

      expect(identical(result, child), isTrue);
    });

    testWidgets(
      'wraps the child in the gold highlight when highlight is true',
      (tester) async {
        final result = TokenRenderingUtil.vocabHighlight(
          highlight: true,
          child: const Text('hola'),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Center(child: result)),
          ),
        );

        // The spoken word is still shown...
        expect(find.text('hola'), findsOneWidget);

        // ...inside a box in the gold vocab colour, matching the typed-message
        // highlight in html_message.dart. The box's own drawing is
        // highlight_style_test.dart's.
        expect(
          tester.widget<HighlightBox>(find.byType(HighlightBox)).color,
          Theme.of(tester.element(find.text('hola'))).pangea.goldFixedDim,
        );
      },
    );

    testWidgets('a caller can pass its own colour', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TokenRenderingUtil.vocabHighlight(
            highlight: true,
            color: PangeaColors.warningKey,
            child: const Text('hola'),
          ),
        ),
      );
      expect(
        tester.widget<HighlightBox>(find.byType(HighlightBox)).color,
        PangeaColors.warningKey,
      );
    });
  });
}
