import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/token_rendering_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The text of a practice example, with every word but the practised one
/// opening its word card on a tap (Will, 2026-12-11), so a learner can look
/// up the words around the target without leaving practice. The practised
/// word has no card, since a card would give the answer away, and is drawn in
/// the activity target-vocab highlight ([exampleTargetSpan]).
///
/// Built from the example's tokens. An example stored without them, or whose
/// tokens do not cover its text, shows its stored text with no word cards.
class ExampleMessageWords extends StatelessWidget {
  final ExampleMessageInfo info;
  final String langCode;
  final TextStyle? style;

  /// Off for grammar practice, where word cards were not asked for.
  final bool wordHelp;

  const ExampleMessageWords({
    required this.info,
    required this.langCode,
    required this.wordHelp,
    this.style,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final spans = wordHelp ? _wordSpans(context) : null;
    return RichText(
      textScaler: MediaQuery.textScalerOf(context),
      text: TextSpan(style: style, children: spans ?? info.exampleMessage),
    );
  }

  /// The example with its words as spans, or null when its tokens do not
  /// cover its text character for character.
  List<InlineSpan>? _wordSpans(BuildContext context) {
    if (info.tokens.isEmpty) return null;
    final markers = info.exampleMessage.where(
      ExampleMessageUtil.isEllipsisMarker,
    );
    final cutBefore =
        info.exampleMessage.isNotEmpty &&
        ExampleMessageUtil.isEllipsisMarker(info.exampleMessage.first);
    final cutAfter =
        info.exampleMessage.length > 1 &&
        ExampleMessageUtil.isEllipsisMarker(info.exampleMessage.last);
    if (markers.length != (cutBefore ? 1 : 0) + (cutAfter ? 1 : 0)) {
      return null;
    }

    final chars = info.exampleMessage
        .where((span) => !ExampleMessageUtil.isEllipsisMarker(span))
        .map((span) => span is TextSpan ? span.text ?? '' : '')
        .join()
        .characters
        .toList();

    final spans = <InlineSpan>[
      if (cutBefore) const TextSpan(text: ExampleMessageUtil.ellipsisBefore),
    ];
    var previousEnd = 0;
    for (final token in info.tokens) {
      final start = token.text.offset - info.textOffset;
      final end = start + token.text.content.characters.length;
      if (start < previousEnd || end > chars.length) return null;
      final slice = chars.sublist(start, end).join();
      if (slice != token.text.content) return null;
      if (start > previousEnd) {
        spans.add(TextSpan(text: chars.sublist(previousEnd, start).join()));
      }
      final isTarget = token.text.offset == info.targetOffset;
      if (isTarget) {
        spans.add(
          exampleTargetSpan(
            slice: slice,
            style: style ?? DefaultTextStyle.of(context).style,
          ),
        );
      } else if (token.lemma.saveVocab) {
        spans.add(
          exampleWordSpan(
            context: context,
            token: token,
            slice: slice,
            style: style ?? DefaultTextStyle.of(context).style,
            langCode: langCode,
            overlayId:
                'practice-example-word-${identityHashCode(info)}-${token.text.offset}',
          ),
        );
      } else {
        spans.add(TextSpan(text: slice));
      }
      previousEnd = end;
    }
    if (previousEnd < chars.length) {
      spans.add(TextSpan(text: chars.sublist(previousEnd).join()));
    }
    if (cutAfter) {
      spans.add(const TextSpan(text: ExampleMessageUtil.ellipsisAfter));
    }
    return spans;
  }
}

/// The practised word, bold in the gold box an activity's target vocab is
/// drawn in ([TokenRenderingUtil.vocabHighlight]), so the learner sees the
/// word the exercise is about the way they see it in an activity.
InlineSpan exampleTargetSpan({
  required String slice,
  required TextStyle style,
}) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  // A WidgetSpan child is already scaled by its placeholder (#7719).
  child: MediaQuery.withNoTextScaling(
    child: TokenRenderingUtil.vocabHighlight(
      highlight: true,
      child: Text(slice, style: style.copyWith(fontWeight: FontWeight.bold)),
    ),
  ),
);

/// One word of a practice example, underlined as the chat underlines a word,
/// that opens its word card on a tap. The card is the chat's own
/// [WordZoomWidget], opened as the call-transcript and activity-vocab cards
/// open it: with no backing message event, so the report flag and emoji
/// reactions stay off and the rest of the card is as in chat.
///
/// [overlayId] must be unique among the words on screen: it keys the card's
/// anchor.
InlineSpan exampleWordSpan({
  required BuildContext context,
  required PangeaToken token,
  required String slice,
  required TextStyle style,
  required String langCode,
  required String overlayId,
}) {
  final linkAndKey = MatrixState.pAnyState.layerLinkAndKey(overlayId);
  return WidgetSpan(
    // A WidgetSpan child is already scaled by its placeholder; scaling its
    // text again squares the device text size (#7719).
    child: MediaQuery.withNoTextScaling(
      child: CompositedTransformTarget(
        link: linkAndKey.link,
        child: HoverBuilder(
          builder: (context, hovered) => MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: linkAndKey.key,
              behavior: HitTestBehavior.translucent,
              onTap: () => _openWordCard(context, token, langCode, overlayId),
              child: UnderlineText(
                text: slice,
                style: style,
                underlineColor: TokenRenderingUtil.underlineColor(
                  context,
                  (style.color ?? Theme.of(context).colorScheme.primary)
                      .withAlpha(200),
                  selected: false,
                  hovered: hovered,
                  isNew: false,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void _openWordCard(
  BuildContext context,
  PangeaToken token,
  String langCode,
  String overlayId,
) {
  OverlayUtil.showPositionedCard(
    context: context,
    cardToShow: WordZoomWidget(
      token: token.text,
      construct: token.vocabConstructID,
      langCode: langCode,
      pos: token.pos,
      morph: token.morph.map((key, value) => MapEntry(key.name, value)),
      event: null,
      enableEmojiSelection: true,
      enableEmojiReactions: false,
      enableAnalyticsNavigation: true,
      onClose: () => MatrixState.pAnyState.closeOverlay(overlayId),
    ),
    displayDetails: PositionedOverlayDisplayDetails(
      overlayKey: overlayId,
      transformTargetId: overlayId,
      // WordZoomWidget draws its own card border (call transcripts, #8797).
      addBorder: false,
      maxWidth: AppConfig.toolbarMinWidth,
      maxHeight: AppConfig.scaledToolbarMaxHeight(context),
    ),
  );
}
