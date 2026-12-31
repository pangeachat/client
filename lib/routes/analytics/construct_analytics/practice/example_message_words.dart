import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/pangea/common/widgets/right_to_left_word_flow.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/token_rendering_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/speak_tapped_word.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_tap_targets.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The text of a practice example, with every word opening its word card on
/// a tap (Will, 2026-12-11), so a learner can look up the words around the
/// target without leaving practice. The practised word is drawn in the
/// activity target-vocab highlight ([exampleTargetSpan]), and while its item
/// is open its card hides the meaning and emojis that would answer it
/// ([concealTarget], Will, 2026-12-12).
///
/// Built from the example's tokens. An example stored without them, or whose
/// tokens do not cover its text, shows its stored text with no word cards.
class ExampleMessageWords extends StatelessWidget {
  final ExampleMessageInfo info;
  final String langCode;
  final TextStyle? style;

  /// Off for grammar practice, where word cards were not asked for.
  final bool wordHelp;

  /// An offline session opens only the cards whose word is saved on the
  /// device ([ConstructIdentifier.wordCardSaved]); the other words stay plain
  /// rather than open a card that cannot load.
  final bool offline;

  /// Whether the practised word's card hides its meaning and emojis
  /// ([WordZoomWidget.concealAnswer]): true while the item it answers is open.
  final bool concealTarget;

  /// The concealed card's emojis, shared by every copy of the practised word
  /// and by each opening of its card.
  final EmojiHints? emojiHints;

  /// The words drawn in the target highlight, compared without case, in place
  /// of the one practised word. A listening item passes every word it asked
  /// for, so the transcript marks all of them or none (Will, 2026-12-12).
  final Set<String>? highlightWords;

  /// An unseen copy that only holds the example's room, whose words need
  /// anchors of their own.
  final bool holdsRoom;

  const ExampleMessageWords({
    required this.info,
    required this.langCode,
    required this.wordHelp,
    this.offline = false,
    this.concealTarget = false,
    this.emojiHints,
    this.highlightWords,
    this.holdsRoom = false,
    this.style,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final spans = wordHelp ? _wordSpans(context) : null;
    final direction = exampleTextDirection(langCode);
    // With its words as buttons, the sentence is also given whole, so a
    // screen reader reads it in its own voice (accessibility doc, #9266).
    return WholeTextSemantics(
      text: info.exampleMessage
          .map((span) => span is TextSpan ? span.text ?? '' : '')
          .join(),
      textInButtons: spans != null,
      child: spans != null && exampleFlowsRightToLeft(spans, direction)
          ? RightToLeftExample(
              spans: spans,
              style: style ?? DefaultTextStyle.of(context).style,
            )
          // The words are widgets, which follow the ambient direction
          // rather than the text's own, so the language sets it here.
          : RichText(
              textScaler: MediaQuery.textScalerOf(context),
              textDirection: direction,
              text: TextSpan(
                style: style,
                children: spans ?? info.exampleMessage,
              ),
            ),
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

    bool highlighted(PangeaToken token) {
      final words = highlightWords;
      return words == null
          ? token.text.offset == info.targetOffset
          : words.contains(token.text.content.toLowerCase());
    }

    // Every copy of the target's word is concealed, not only the one at the
    // target's position, so a second copy cannot show the answer.
    final targetConstruct = info.tokens
        .where((t) => t.text.offset == info.targetOffset)
        .map((t) => t.vocabConstructID)
        .firstOrNull;
    final run = <ExampleWord>[
      for (final token in info.tokens)
        if (token.lemma.saveVocab &&
            (!offline || token.vocabConstructID.wordCardSaved))
          (
            token: token,
            overlayId:
                'practice-example-${holdsRoom ? 'room' : 'word'}-'
                '${identityHashCode(info)}-${token.text.offset}',
            isTarget: highlighted(token),
            conceal:
                concealTarget &&
                (token.text.offset == info.targetOffset ||
                    (targetConstruct != null &&
                        token.vocabConstructID == targetConstruct)),
            emojiHints: emojiHints,
            offline: offline,
          ),
    ];
    var runIndex = 0;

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
      if (runIndex < run.length && identical(run[runIndex].token, token)) {
        spans.add(
          exampleWordSpan(
            context: context,
            word: run[runIndex++],
            run: run,
            slice: slice,
            style: style ?? DefaultTextStyle.of(context).style,
            langCode: langCode,
          ),
        );
      } else if (highlighted(token)) {
        // A target offline with no saved card is still highlighted.
        spans.add(
          exampleTargetSpan(
            slice: slice,
            style: style ?? DefaultTextStyle.of(context).style,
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
    return joinExamplePunctuation(
      spans,
      style: style ?? DefaultTextStyle.of(context).style,
      textDirection: exampleTextDirection(langCode),
    );
  }
}

/// The practised word, bold in the gold box an activity's target vocab is
/// drawn in ([TokenRenderingUtil.vocabHighlight]), so the learner sees the
/// word the exercise is about the way they see it in an activity.
InlineSpan exampleTargetSpan({
  required String slice,
  required TextStyle style,
}) => exampleWordWidgetSpan(
  TokenRenderingUtil.vocabHighlight(
    highlight: true,
    child: Text(slice, style: style.copyWith(fontWeight: FontWeight.bold)),
  ),
);

final RegExp _whitespace = RegExp(r'\s');

/// The most marks drawn with one word, enough for "?!", "..." or "”。". A
/// longer run, as a row of full stops, leaves its rest as plain text that can
/// wrap, so the word keeps its room in the span even where each mark is as
/// wide as a letter, as full-width Chinese punctuation is.
const int _maxJoinedMarks = 3;

/// One punctuation mark. Emoji and other symbols are not punctuation and are
/// never joined; nor is a mark that an emoji is built on ("‼️", a keycap),
/// which would be cut in half.
const String _mark = r'\p{P}(?![\uFE0F\u20E3])';

/// A no-break space before a mark, as French writes ("va ?").
const String _noBreakSpace = '(?:[\u00A0\u202F](?=\\p{P}))?';

/// The marks that follow a word, and those of them that are not opening
/// brackets or quotes.
final RegExp _marksAfterWord = RegExp(
  '^$_noBreakSpace(?:$_mark){1,$_maxJoinedMarks}',
  unicode: true,
);
final RegExp _closingMarksAfterWord = RegExp(
  '^$_noBreakSpace(?:(?![\\p{Ps}\\p{Pi}])$_mark){1,$_maxJoinedMarks}',
  unicode: true,
);

/// The marks ending a run of plain text, and those of them that are opening
/// brackets or quotes.
final RegExp _marksBeforeWord = RegExp(
  '\\p{P}{1,$_maxJoinedMarks}\$',
  unicode: true,
);
final RegExp _openingMarksBeforeWord = RegExp(
  '[\\p{Ps}\\p{Pi}]{1,$_maxJoinedMarks}\$',
  unicode: true,
);

/// [spans] with the punctuation between an example's words kept on the line
/// of the word it belongs to. A line may always break on either side of a
/// word drawn as a widget, and no joining character stops it, so a sentence
/// that just filled its line dropped its full stop alone onto the next
/// (#10339). The punctuation is therefore drawn inside the word's own span,
/// beside the word and outside its tap target, highlight and underline:
///
/// - punctuation directly after a word goes with that word ("forma.",
///   "„Hallo“.");
/// - punctuation directly before a word goes with it when a space, or the
///   start of the example, sets it apart from the word before ("¿Cuánto",
///   " (como");
/// - with no space between two words, as in Chinese, an opening bracket or
///   quote goes with the word after it and every other mark with the word
///   before ("说：" then "“你好"), so a mark such as "，" or a hyphen may end
///   the line. Which quotes open is Unicode's reading, and German closes
///   with one that Unicode calls opening, so it is asked only here.
///
/// The plain spans must be bare text, as the example builders make them, and
/// the word spans come from [exampleWordWidgetSpan]. [style] is the
/// sentence's whole style, and [textDirection] its direction, which the widgets do not
/// take from the text.
List<InlineSpan> joinExamplePunctuation(
  List<InlineSpan> spans, {
  required TextStyle style,
  required TextDirection textDirection,
}) {
  // Each word widget with the punctuation to draw before and after it.
  final pieces = <({InlineSpan span, String before, String after})>[];
  var index = 0;
  while (index < spans.length) {
    final span = spans[index];
    if (span is! TextSpan) {
      pieces.add((span: span, before: '', after: ''));
      index++;
      continue;
    }
    final opensExample = index == 0;
    final run = StringBuffer();
    while (index < spans.length && spans[index] is TextSpan) {
      final plain = spans[index] as TextSpan;
      assert(plain.children == null && plain.style == null);
      run.write(plain.text ?? '');
      index++;
    }
    var text = run.toString();
    if (pieces.isNotEmpty && pieces.last.span is WidgetSpan) {
      final setApart = index >= spans.length || _whitespace.hasMatch(text);
      final marks =
          (setApart ? _marksAfterWord : _closingMarksAfterWord)
              .firstMatch(text)
              ?.group(0) ??
          '';
      text = text.substring(marks.length);
      final word = pieces.removeLast();
      pieces.add((span: word.span, before: word.before, after: marks));
    }
    var before = '';
    if (index < spans.length) {
      final setApart = opensExample || _whitespace.hasMatch(text);
      before =
          (setApart ? _marksBeforeWord : _openingMarksBeforeWord)
              .firstMatch(text)
              ?.group(0) ??
          '';
      text = text.substring(0, text.length - before.length);
    }
    if (text.isNotEmpty) {
      pieces.add((span: TextSpan(text: text), before: '', after: ''));
    }
    if (before.isNotEmpty) {
      // The next span is a word widget: the loop's next turn adds it.
      pieces.add((span: spans[index], before: before, after: ''));
      index++;
    }
  }

  // Drawn as the sentence's plain text is: in [style] alone.
  Widget punctuation(String text) => ExcludeSemantics(
    child: RichText(
      textDirection: textDirection,
      text: TextSpan(text: text, style: style),
    ),
  );
  return [
    for (final piece in pieces)
      if (piece.span case final WidgetSpan word
          when piece.before.isNotEmpty || piece.after.isNotEmpty)
        exampleWordWidgetSpan(
          Directionality(
            textDirection: textDirection,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                if (piece.before.isNotEmpty) punctuation(piece.before),
                // A word wider than the line wraps inside its span.
                Flexible(child: word.child),
                if (piece.after.isNotEmpty) punctuation(piece.after),
              ],
            ),
          ),
        )
      else
        piece.span,
  ];
}

/// Whether an example of [spans] in [direction] is laid out by
/// [RightToLeftExample]: a right-to-left sentence with words drawn as
/// widgets, which a paragraph would place in reverse.
bool exampleFlowsRightToLeft(List<InlineSpan> spans, TextDirection direction) =>
    direction == TextDirection.rtl && spans.any((span) => span is WidgetSpan);

/// A run of spaces and line breaks, or a run of anything else. A no-break
/// space is not a space here: it holds its neighbours together.
final RegExp _spacesOrText = RegExp(r'[ \t\r\n]+|[^ \t\r\n]+');

/// A right-to-left example whose words are widgets, with its words in
/// reading order on every line ([RightToLeftWordFlow], which the chat lays
/// its right-to-left messages out with).
///
/// [spans] are an example's, as [joinExamplePunctuation] returns them: word
/// widgets from [exampleWordWidgetSpan] among bare text. Each word and each
/// stretch of text between two spaces is drawn as a paragraph of its own in
/// [style], the sentence's whole style, so it is scaled and set on its
/// baseline exactly as it was inside the sentence's one paragraph, and the
/// paragraphs are then set on one baseline per line. Two words of a
/// left-to-right language in a row are placed right to left, as the chat
/// places them.
class RightToLeftExample extends StatelessWidget {
  final List<InlineSpan> spans;
  final TextStyle style;

  const RightToLeftExample({
    required this.spans,
    required this.style,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    // Every piece is at least as tall as a line of the sentence's text, as
    // a line of the one paragraph was.
    final strut = StrutStyle.fromTextStyle(style);
    final space = TextPainter(
      text: TextSpan(text: ' ', style: style),
      textDirection: TextDirection.rtl,
      textScaler: textScaler,
      strutStyle: strut,
    )..layout();
    final spaceWidth = space.width;
    final lineHeight = space.height;
    final baseline = space.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    space.dispose();

    // A [Wrap] cannot set its children on a baseline, so each piece puts
    // its own at the same distance from its top.
    Widget piece(InlineSpan span) => Baseline(
      baseline: baseline,
      baselineType: TextBaseline.alphabetic,
      child: RichText(
        textScaler: textScaler,
        textDirection: TextDirection.rtl,
        strutStyle: strut,
        text: TextSpan(style: style, children: [span]),
      ),
    );

    final lines = <List<List<Widget>>>[[]];
    var word = <Widget>[];
    void endWord() {
      if (word.isNotEmpty) lines.last.add(word);
      word = [];
    }

    for (final span in spans) {
      if (span is! TextSpan) {
        word.add(piece(span));
        continue;
      }
      assert(span.children == null && span.style == null);
      for (final match in _spacesOrText.allMatches(span.text ?? '')) {
        final run = match.group(0)!;
        if (run.trim().isNotEmpty) {
          word.add(piece(TextSpan(text: run)));
          continue;
        }
        endWord();
        for (var i = 0; i < '\n'.allMatches(run).length; i++) {
          lines.add([]);
        }
      }
    }
    endWord();

    return RightToLeftWordFlow(
      lines: lines,
      spaceWidth: spaceWidth,
      lineHeight: lineHeight,
      crossAxisAlignment: WrapCrossAlignment.start,
    );
  }
}

/// A word of an example that is drawn as a widget, set on the baseline of the
/// sentence around it. The punctuation and spaces between the words are plain
/// text, so a word placed by its box (its middle or its bottom) sits off
/// their line by however much its box differs from theirs, and a bold word
/// differs from a plain one (#10339).
WidgetSpan exampleWordWidgetSpan(Widget child) => WidgetSpan(
  alignment: PlaceholderAlignment.baseline,
  baseline: TextBaseline.alphabetic,
  // A WidgetSpan child is already scaled by its placeholder; scaling its
  // text again squares the device text size (#7719).
  child: MediaQuery.withNoTextScaling(child: child),
);

/// One word of a practice example, underlined as the chat underlines a word,
/// that opens its word card on a tap. The card is the chat's own
/// [WordZoomWidget], opened as the call-transcript and activity-vocab cards
/// open it: with no backing message event, so the report flag and emoji
/// reactions stay off and the rest of the card is as in chat.
///
/// [run] is every tappable word of the same text, [word] among them; while
/// one card is open, a tap on another word of the run opens its card in one
/// tap ([WordTapTargets]). Each [ExampleWord.overlayId] must be unique among
/// the words on screen: it keys the card's anchor.
/// The overlay id of the example word whose card is open, so that word is
/// drawn selected: underlined in purple, as a selected word is in the chat
/// (Will, 2026-12-12).
final ValueNotifier<String?> _openExampleWord = ValueNotifier(null);

void _clearOpenExampleWord(String overlayId) {
  if (_openExampleWord.value == overlayId) _openExampleWord.value = null;
}

/// The direction an example in [langCode] is laid out in: its words are
/// widgets, which follow the ambient direction rather than the text's own,
/// so a right-to-left language must set it. Falls back on the language code
/// when the language list has not loaded.
TextDirection exampleTextDirection(String langCode) =>
    PLanguageStore.byLangCode(langCode)?.textDirection ??
    (LanguageConstants.rtlLanguageCodes.contains(
          langCode.split('-').first.toLowerCase(),
        )
        ? TextDirection.rtl
        : TextDirection.ltr);

/// A soft rounded tint behind a word, for marking it without changing its
/// width or its text colour: the read-aloud item marks the words heard and
/// missed with it, and a word that changed size would move the sentence
/// (Will, 2026-12-12). So that colour is not the only mark, [mark] adds a
/// shape too: an outline round a word heard, a bar under a word missed. A
/// decoration's border takes no layout room, so the width still holds.
Widget exampleWordTint({
  required Color color,
  required Widget child,
  ExampleWordMark mark = ExampleWordMark.none,
}) => DecoratedBox(
  decoration: BoxDecoration(
    color: color.withAlpha(70),
    borderRadius: BorderRadius.circular(6.0),
    border: switch (mark) {
      ExampleWordMark.none => null,
      ExampleWordMark.heard => Border.all(color: color, width: 1.5),
      ExampleWordMark.missed => Border(
        bottom: BorderSide(color: color, width: 2.5),
      ),
    },
  ),
  child: child,
);

/// The shape that marks a tinted word besides its colour.
enum ExampleWordMark { none, heard, missed }

InlineSpan exampleWordSpan({
  required BuildContext context,
  required ExampleWord word,
  required List<ExampleWord> run,
  required String slice,
  required TextStyle style,
  required String langCode,
  Color? tint,
  ExampleWordMark mark = ExampleWordMark.none,
}) {
  final linkAndKey = MatrixState.pAnyState.layerLinkAndKey(word.overlayId);
  return exampleWordWidgetSpan(
    CompositedTransformTarget(
      link: linkAndKey.link,
      child: HoverBuilder(
        // An InkWell, not a bare gesture, so the word takes keyboard focus,
        // shows it, and opens on Enter or Space.
        builder: (_, hovered) => Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: linkAndKey.key,
            mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(6.0),
            splashFactory: NoSplash.splashFactory,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Theme.of(context).colorScheme.primary.withAlpha(60),
            onTap: () => _openWordCard(context, word, run, langCode),
            child: ValueListenableBuilder<String?>(
              valueListenable: _openExampleWord,
              builder: (context, openWord, _) {
                final onPrimary = Theme.of(context).colorScheme.onPrimary;
                // Purple, except on the learner's own purple bubble, where
                // the bubble's text colour shows instead.
                final purple = style.color == onPrimary
                    ? onPrimary
                    : Theme.of(context).colorScheme.primary;
                final underline = UnderlineText(
                  text: slice,
                  style: word.isTarget
                      ? style.copyWith(fontWeight: FontWeight.bold)
                      : style,
                  underlineColor: TokenRenderingUtil.underlineColor(
                    context,
                    purple.withAlpha(200),
                    selected: openWord == word.overlayId,
                    hovered: hovered,
                    isNew: false,
                  ),
                );
                if (tint != null) {
                  return exampleWordTint(
                    color: tint,
                    mark: mark,
                    child: underline,
                  );
                }
                return word.isTarget
                    ? TokenRenderingUtil.vocabHighlight(
                        highlight: true,
                        child: underline,
                      )
                    : underline;
              },
            ),
          ),
        ),
      ),
    ),
  );
}

/// A tappable word of an example and the id its card is anchored at.
typedef ExampleWord = ({
  PangeaToken token,
  String overlayId,
  bool isTarget,
  bool conceal,
  EmojiHints? emojiHints,

  /// In an offline session the card leaves out what needs the network.
  bool offline,
});

void _openWordCard(
  BuildContext context,
  ExampleWord word,
  List<ExampleWord> run,
  String langCode,
) {
  if (!context.mounted) return;
  final token = word.token;
  final overlayId = word.overlayId;
  // The word's audio can fall back to the server, so an offline session
  // does not play it.
  if (!word.offline) speakTappedWord(token, langCode);
  _openExampleWord.value = overlayId;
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
      concealAnswer: word.conceal,
      emojiHints: word.conceal ? word.emojiHints : null,
      offline: word.offline,
      onClose: () {
        _clearOpenExampleWord(overlayId);
        MatrixState.pAnyState.closeOverlay(overlayId);
      },
    ),
    displayDetails: PositionedOverlayDisplayDetails(
      overlayKey: overlayId,
      onDismiss: () => _clearOpenExampleWord(overlayId),
      transformTargetId: overlayId,
      // WordZoomWidget draws its own card border (call transcripts, #8797).
      addBorder: false,
      maxWidth: AppConfig.toolbarMinWidth,
      maxHeight: AppConfig.scaledToolbarMaxHeight(context),
      // Above or below the whole message, never over it, as in chat.
      keepMessageClear: true,
      // Taps on the card's own body never fall through to a word under it.
      blockPointerThrough: true,
      aboveBackdrop: WordTapTargets(
        targets: [
          for (final other in run)
            if (other.overlayId != overlayId)
              (
                targetId: other.overlayId,
                onTap: () => _openWordCard(context, other, run, langCode),
              ),
        ],
      ),
    ),
  );
}
