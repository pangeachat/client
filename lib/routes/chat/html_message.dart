import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:collection/collection.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:go_router/go_router.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_vocab_matcher.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/pangea/common/widgets/shimmer_background.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/token_rendering_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';
import 'package:fluffychat/routes/chat/html_message_parse_cache.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/token_practice_button.dart';
import 'package:fluffychat/routes/chat/toolbar/message_selection_overlay.dart';
import 'package:fluffychat/routes/chat/toolbar/message_toolbar_host.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/token_emoji_button.dart';
import 'package:fluffychat/utils/code_highlight_theme.dart';
import 'package:fluffychat/utils/event_checkbox_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/user_dialog.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import '../../utils/url_launcher.dart';

class HtmlMessage extends StatelessWidget {
  final String html;
  final Room room;
  final Color textColor;
  final double fontSize;
  final TextStyle linkStyle;
  final void Function(LinkableElement) onOpen;
  final String? eventId;
  final Set<Event>? checkboxCheckedEvents;
  final bool limitHeight;

  // #Pangea
  final MessageOverlayController? overlayController;
  final PangeaMessageEvent? pangeaMessageEvent;
  final MessageToolbarHost controller;
  final Event event;
  final Event? nextEvent;
  final Event? prevEvent;
  final bool isTransitionAnimation;
  final bool isPracticeMode;
  final bool useTokenKeys;

  /// Rendered as an example-message chip on a construct's analytics details
  /// page. Selects that render context's token target-key namespace so the
  /// chip does not collide with the same event in the open chat timeline —
  /// see [PangeaToken.analyticsExampleTargetKey].
  final bool isAnalyticsExample;
  final void Function(PangeaToken)? onClick;

  /// Overrides the room-activity vocab lemmas as the gold-highlight set —
  /// used by the analytics example messages to mark the construct's forms.
  /// Must already be lower-cased (see [ActivityVocabMatcher]).
  final Set<String>? vocabLemmas;

  /// Where the target vocab appears in this message, computed once per build
  /// so the per-token render loop doesn't re-walk the tokens (issue #7659).
  /// Defaults to the room activity's target vocab; matches nothing when
  /// neither an override nor an activity plan exists.
  late final ActivityVocabMatcher _vocabMatcher = ActivityVocabMatcher(
    tokens ?? const [],
    vocabLemmas ?? controller.room.activityPlan?.vocabLemmas,
  );

  /// Message-level inputs of the per-node render, computed once per build
  /// instead of once per HTML node (issue #8393): the message text style
  /// runs emoji regexes over the body, and the new-token set walks the
  /// message representations.
  late final TextStyle? _messageTextStyle = pangeaMessageEvent != null
      ? AppConfig.messageTextStyle(pangeaMessageEvent!.event, textColor)
      : null;

  late final Set<PangeaTokenText> _newTokens =
      pangeaMessageEvent != null && !pangeaMessageEvent!.ownMessage
      ? TokensUtil.instance.getNewTokensByEvent(pangeaMessageEvent!)
      : <PangeaTokenText>{};

  late final TokenRenderingUtil _renderer = TokenRenderingUtil();
  // Pangea#

  HtmlMessage({
    super.key,
    required this.html,
    required this.room,
    required this.fontSize,
    required this.linkStyle,
    this.textColor = Colors.black,
    required this.onOpen,
    this.eventId,
    this.checkboxCheckedEvents,
    this.limitHeight = true,
    // #Pangea
    this.overlayController,
    required this.event,
    this.pangeaMessageEvent,
    required this.controller,
    this.nextEvent,
    this.prevEvent,
    this.onClick,
    this.isTransitionAnimation = false,
    this.isPracticeMode = false,
    this.useTokenKeys = false,
    this.isAnalyticsExample = false,
    this.vocabLemmas,
    // Pangea#
  });

  /// Keep in sync with: https://spec.matrix.org/latest/client-server-api/#mroommessage-msgtypes
  static const Set<String> allowedHtmlTags = {
    'font',
    'del',
    's',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'p',
    'a',
    'ul',
    'ol',
    'sup',
    'sub',
    'li',
    'b',
    'i',
    'u',
    'strong',
    'em',
    'strike',
    'code',
    'hr',
    'br',
    'div',
    'table',
    'thead',
    'tbody',
    'tr',
    'th',
    'td',
    'caption',
    'pre',
    'span',
    'img',
    'details',
    'summary',
    // Not in the allowlist of the matrix spec yet but should be harmless:
    'ruby',
    'rp',
    'rt',
    'html',
    'body',
    // #Pangea
    'token',
    'nontoken',
    // Pangea#
  };

  static const Set<String> ignoredHtmlTags = {'mx-reply'};

  /// We add line breaks before these tags:
  static const Set<String> blockHtmlTags = {
    'p',
    'ul',
    'ol',
    'pre',
    'div',
    'table',
    'details',
    'blockquote',
  };

  /// We add line breaks before these tags:
  static const Set<String> fullLineHtmlTag = {
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'li',
  };

  // #Pangea
  static final RegExp _digitRegex = RegExp(r'[0-9]');
  static const Set<String> _skippedPos = {'SYM'};

  /// The display representation's raw token list. Also the parse-cache
  /// identity key: the list object is stable across rebuilds while nothing
  /// changed, and is replaced when tokens arrive or the display language
  /// switches (issue #8423).
  late final List<PangeaToken>? _displayTokens =
      pangeaMessageEvent?.messageDisplayRepresentation?.tokens;

  /// Interactive tokens of the display representation, computed once per
  /// build so the per-token loops in [_addTokenTags] and [_renderHtml] don't
  /// refilter the list on every call (issue #8393).
  late final List<PangeaToken>? tokens = _displayTokens
      ?.where(
        (t) =>
            !_skippedPos.contains(t.pos) &&
            !t.lemma.text.contains(_digitRegex) &&
            // Messages from before May 2026 can hold a token for a line
            // break. It is no word, and as one the break would not be drawn.
            t.text.content.trim().isNotEmpty,
      )
      .toList();

  /// Reversed so that on a position collision the first token in [tokens]
  /// wins, matching the previous firstWhereOrNull lookup.
  late final Map<String, PangeaToken> _tokensByPosition = {
    for (final token in (tokens ?? const <PangeaToken>[]).reversed)
      '${token.text.offset}:${token.text.length}': token,
  };

  PangeaToken? getToken(String text, int offset, int length) =>
      _tokensByPosition['$offset:$length'];

  String _addTokenTags() {
    if (html.contains("<a href")) return html;

    final regex = RegExp(r'(<[^>]+>)');
    final matches = regex.allMatches(html);
    final List<String> result = <String>[];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        result.add(html.substring(lastEnd, match.start)); // Text before tag
      }
      result.add(match.group(0)!); // The tag itself
      lastEnd = match.end;
    }

    if (lastEnd < html.length) {
      result.add(html.substring(lastEnd)); // Remaining text after last tag
    }

    final replyTagIndex = result.indexWhere(
      (string) => string.contains('<mx-reply>'),
    );
    if (replyTagIndex != -1) {
      final closingReplyTagIndex = result.indexWhere(
        (string) => string.contains('</mx-reply>'),
        replyTagIndex,
      );
      if (closingReplyTagIndex != -1) {
        result.replaceRange(replyTagIndex, closingReplyTagIndex + 1, [
          result.sublist(replyTagIndex, closingReplyTagIndex + 1).join(),
        ]);
      }
    }

    int position = 0;
    final tokenPositions = tokens != null
        ? TokensUtil.instance.getAdjacentTokenPositions(event.eventId, tokens!)
        : [];

    for (final TokenPosition tokenPosition in tokenPositions) {
      final tokenSpanText = tokens!
          .sublist(tokenPosition.startIndex, tokenPosition.endIndex + 1)
          .map((t) => t.text.content)
          .join();

      final substringIndex = result.indexWhere(
        (string) =>
            string.contains(tokenSpanText) &&
            !(string.startsWith('<') && string.endsWith('>')),
        position,
      );

      if (substringIndex == -1) continue;
      int tokenIndex = result[substringIndex].indexOf(tokenSpanText);
      if (tokenIndex == -1) continue;

      final beforeSubstring = result[substringIndex].substring(0, tokenIndex);
      if (beforeSubstring.length != beforeSubstring.characters.length) {
        tokenIndex = beforeSubstring.characters.length;
      }

      final int tokenLength = tokenSpanText.characters.length;
      final before = result[substringIndex].characters
          .take(tokenIndex)
          .toString();
      final after = result[substringIndex].characters
          .skip(tokenIndex + tokenLength)
          .toString();

      result.replaceRange(substringIndex, substringIndex + 1, [
        if (before.isNotEmpty) before,
        '<token offset="${tokenPosition.token!.text.offset}" length="${tokenPosition.token!.text.length}">$tokenSpanText</token>',
        if (after.isNotEmpty) after,
      ]);

      position = substringIndex;
    }

    for (int i = 0; i < result.length; i++) {
      if (!result[i].startsWith('<') && !result[i].endsWith('>')) {
        result[i] = '<nontoken>${result[i]}</nontoken>';
      }
    }

    return result.join().trim();
  }

  /// Lays out the children of [node], one element, in the message's
  /// direction.
  ///
  /// Flutter places inline widgets left-to-right even inside a right-to-left
  /// paragraph, and every word of a tokenized message is an inline widget, so
  /// a right-to-left paragraph of them reads backwards within each line
  /// (#10075). A right-to-left element holding widgets is laid out as a
  /// right-to-left [Wrap] instead, one per line, which orders its children by
  /// direction and wraps in reading order. Everything else stays a paragraph.
  Widget _flow(
    dom.Element node,
    BuildContext context,
    TextStyle style,
    int depth,
    TextStyle spaceStyle,
  ) {
    if (!_flowsRightToLeft(node)) {
      final isRtlText = _isRightToLeft && node.localName == 'nontoken';
      // Text with its lines to itself, such as a whole message before its
      // tokens arrive, is as wide as its longest line, as its words will be
      // in the [Wrap] below; a paragraph that wraps would fill its box
      // (#10160). Text beside another piece, such as a bold word, still fills
      // the box, so that it starts on a line of its own when it wraps.
      final hasOwnLines =
          isRtlText && node.attributes.containsKey(_ownLinesAttribute);
      return RichText(
        textScaler: TextScaler.noScaling,
        textWidthBasis: hasOwnLines
            ? TextWidthBasis.longestLine
            : TextWidthBasis.parent,
        strutStyle: isRtlText ? _rtlStrut(style) : null,
        text: TextSpan(
          style: style,
          children: _renderWithLineBreaks(
            node.nodes,
            context,
            style,
            depth: depth,
          ),
        ),
      );
    }

    // Lines of words; a word is the pieces with no space between them, such
    // as a token and the full stop after it, kept together on one line. The
    // spaces between words become the Wrap's spacing, which, like a
    // paragraph's trailing space, takes no room at the end of a line, so the
    // words wrap where the plain text did.
    final lines = <List<List<Widget>>>[[]];
    var word = <Widget>[];
    void endWord() {
      if (word.isNotEmpty) lines.last.add(word);
      word = [];
    }

    final onlyElements = node.nodes
        .whereType<dom.Element>()
        .where((e) => e.localName != 'nontoken')
        .toList();
    void lineBreaks(String text) {
      endWord();
      for (var i = 0; i < '\n'.allMatches(text).length; i++) {
        lines.add([]);
      }
    }

    // A run of plain text, such as the whole message before its tokens
    // arrive or a number between two words, is split at its line breaks and
    // at the edges of its spaces. Each break starts a new line, and the
    // spaces around the text become the gap between words, as they do
    // around a token, so the text takes no extra room.
    final isOnlyText = node.nodes.every(
      (n) => n is dom.Element && {'nontoken', 'br'}.contains(n.localName),
    );
    final children = <dom.Node>[
      for (final child in node.nodes)
        if (child is dom.Element &&
            child.localName == 'nontoken' &&
            child.text.trim().isNotEmpty)
          for (final (i, part) in child.text.split('\n').indexed) ...[
            if (i > 0) dom.Text('\n'),
            if (part != part.trimLeft()) dom.Text(' '),
            if (part.trim().isNotEmpty) ...[
              dom.Element.tag('nontoken')
                ..text = part.trim()
                ..attributes.addAll({if (isOnlyText) _ownLinesAttribute: ''}),
              if (part != part.trimRight()) dom.Text(' '),
            ],
          ]
        else
          child,
    ];

    final spacePainter = TextPainter(
      text: TextSpan(text: ' ', style: spaceStyle),
      textDirection: TextDirection.rtl,
    )..layout();
    final spaceWidth = spacePainter.width;
    final lineHeight = spacePainter.height;
    spacePainter.dispose();

    // Whether a block's line breaks were just added, so the line break that
    // separates blocks in the HTML source adds no blank line of its own.
    var afterBlock = false;
    bool isSpace(dom.Node n) =>
        (n is! dom.Element || n.localName == 'nontoken') &&
        (n.text ?? '').trim().isEmpty;
    // The nearest node on [step]'s side of [i] that is not a space, or null
    // at the element's edge.
    dom.Node? neighbor(int i, int step) {
      for (var j = i + step; j >= 0 && j < children.length; j += step) {
        if (!isSpace(children[j])) return children[j];
      }
      return null;
    }

    bool startsLines(dom.Node? n) =>
        n == null ||
        n is dom.Element &&
            (blockHtmlTags.contains(n.localName) ||
                fullLineHtmlTag.contains(n.localName));
    for (final (i, child) in children.indexed) {
      final text = child.text ?? '';
      if (text.trim().isEmpty && text.contains('\n')) {
        // Line breaks between sentences of a plain-text message. A break
        // at the element's edges or right after a block, such as the ones
        // a markdown renderer puts inside a list, only formats the source.
        // A break after a word still puts a block that follows on its own
        // line.
        if (!afterBlock &&
            !startsLines(neighbor(i, -1)) &&
            neighbor(i, 1) != null) {
          lineBreaks(text);
        }
        continue;
      }
      afterBlock = false;
      if (text.trim().isEmpty &&
          (child is! dom.Element || child.localName == 'nontoken')) {
        // A space between words.
        endWord();
        continue;
      }
      final span = _renderHtml(child, context, style, depth: depth + 1);
      final plain = span.toPlainText();
      final isRule = child is dom.Element && child.localName == 'hr';
      if (plain.trim().isEmpty && !_containsWidget(span)) {
        // A <br>, or an element that draws nothing.
        if (plain.contains('\n')) {
          lineBreaks(plain);
          // A <br> is often followed by a line break in the HTML source,
          // which adds no blank line of its own.
          afterBlock = true;
        } else {
          endWord();
        }
      } else if (isRule) {
        // A divider takes a line of its own.
        endWord();
        if (lines.last.isNotEmpty) lines.add([]);
        lines.last.add([(span as WidgetSpan).child]);
        lines.add([]);
      } else {
        final piece = span is WidgetSpan
            ? span.child
            : RichText(
                textScaler: TextScaler.noScaling,
                text: TextSpan(style: style, children: [span]),
              );
        if (text != text.trimLeft()) endWord();
        word.add(piece);
        if (text != text.trimRight()) endWord();
      }
      final breaks = _lineBreaksAfter(child, onlyElements);
      if (breaks > 0) {
        endWord();
        afterBlock = true;
      }
      for (var i = 0; i < breaks; i++) {
        lines.add([]);
      }
    }
    endWord();

    final crossAlignment = isPracticeMode
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.center;
    return _WholePixelWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            if (line.isEmpty)
              // A blank line, as tall as a line of text.
              SizedBox(height: lineHeight)
            else
              Wrap(
                textDirection: TextDirection.rtl,
                spacing: spaceWidth,
                crossAxisAlignment: isPracticeMode
                    ? WrapCrossAlignment.end
                    : WrapCrossAlignment.center,
                children: [
                  for (final pieces in line)
                    pieces.length == 1
                        ? pieces.single
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            textDirection: TextDirection.rtl,
                            crossAxisAlignment: crossAlignment,
                            children: pieces,
                          ),
                ],
              ),
        ],
      ),
    );
  }

  /// Whether [node] is laid out by [_flow]'s right-to-left [Wrap]: a
  /// right-to-left message's element holding words, which render as widgets.
  bool _flowsRightToLeft(dom.Element node) =>
      _isRightToLeft && node.querySelector('token, nontoken') != null;

  /// Marks a run of text that [_flow] puts on lines with nothing else.
  static const _ownLinesAttribute = 'data-own-lines';

  bool get _isRightToLeft =>
      pangeaMessageEvent?.textDirection == TextDirection.rtl;

  /// Gives every line of a right-to-left message's text one height, whatever
  /// fonts are on it. Arabic letters and the spaces and full stops between
  /// them can come from different fonts, and a line that mixes fonts is taller
  /// than a word alone, so without this the message gets shorter when its
  /// tokens arrive and each word is laid out by itself (#10160).
  static StrutStyle _rtlStrut(TextStyle style) =>
      StrutStyle.fromTextStyle(style, forceStrutHeight: true);

  /// How many line breaks [_renderWithLineBreaks] puts after [node].
  static int _lineBreaksAfter(dom.Node node, List<dom.Element> onlyElements) {
    if (node is! dom.Element ||
        onlyElements.indexOf(node) >= onlyElements.length - 1) {
      return 0;
    }
    if (blockHtmlTags.contains(node.localName)) return 2;
    if (fullLineHtmlTag.contains(node.localName)) return 1;
    return 0;
  }

  /// The lines of [nontoken], a run of text between words or tags, without
  /// the line breaks that only format the HTML source: those after a `<br>`,
  /// and a single one with no word beside it, such as between two blocks.
  ///
  /// A run with nothing beside it on its lines, such as a whole message
  /// before its tokens arrive, stays in one piece.
  static List<String> _linesOf(dom.Element nontoken) {
    final previous = nontoken.previousElementSibling?.localName;
    final next = nontoken.nextElementSibling?.localName;
    final text = previous == 'br'
        ? nontoken.text.replaceFirst(RegExp(r'^\n+'), '')
        : nontoken.text;
    if ((previous == null || previous == 'br') &&
        (next == null || next == 'br')) {
      return [text];
    }
    final besideWord =
        previous == 'token' ||
        previous != null &&
            !blockHtmlTags.contains(previous) &&
            !fullLineHtmlTag.contains(previous) &&
            next == 'token';
    return text == '\n' && !besideWord ? const [] : text.split('\n');
  }

  static bool _containsWidget(InlineSpan span) {
    var found = false;
    span.visitChildren((child) {
      if (child is WidgetSpan) found = true;
      return !found;
    });
    return found;
  }
  // Pangea#

  /// Adding line breaks before block elements.
  List<InlineSpan> _renderWithLineBreaks(
    dom.NodeList nodes,
    // #Pangea
    // BuildContext context, {
    BuildContext context,
    TextStyle textStyle, {
    // Pangea#
    int depth = 1,
  }) {
    // #Pangea
    // final onlyElements = nodes.whereType<dom.Element>().toList();
    final onlyElements = nodes
        .whereType<dom.Element>()
        .where((e) => e.localName != 'nontoken')
        .toList();
    // Pangea#
    return [
      for (var i = 0; i < nodes.length; i++) ...[
        // Actually render the node child:
        // #Pangea
        // _renderHtml(nodes[i], context, depth: depth + 1),
        _renderHtml(nodes[i], context, textStyle, depth: depth + 1),
        // Pangea#
        // Add linebreaks between blocks:
        if (nodes[i] is dom.Element &&
            onlyElements.indexOf(nodes[i] as dom.Element) <
                onlyElements.length - 1) ...[
          if (blockHtmlTags.contains((nodes[i] as dom.Element).localName))
            const TextSpan(text: '\n\n'),
          if (fullLineHtmlTag.contains((nodes[i] as dom.Element).localName))
            const TextSpan(text: '\n'),
        ],
      ],
    ];
  }

  /// Transforms a Node to an InlineSpan.
  ///
  /// **Nothing under a `WidgetSpan` here may scale its own text.** The
  /// paragraph these spans are rendered into carries the device text scaler,
  /// and `RichText` scales every `WidgetSpan` child a second time on top of
  /// that: it wraps each one in `_AutoScaleInlineWidget`, which lays the child
  /// out unscaled and then paints it through a scale transform
  /// (flutter#126962). A span child that reads the scaler itself therefore
  /// renders at scale squared — at the browser's largest font size, message
  /// text half again as large as the rest of the app (#7719).
  ///
  /// So each span child below is pinned to `TextScaler.noScaling` where it
  /// takes a scaler, and wrapped in `MediaQuery.withNoTextScaling` where it
  /// resolves one itself, leaving the placeholder as the single scaler.
  // #Pangea
  // InlineSpan _renderHtml(dom.Node node, BuildContext context, {int depth = 1}) {
  InlineSpan _renderHtml(
    dom.Node node,
    BuildContext context,
    TextStyle textStyle, {
    int depth = 1,
  }) {
    // Pangea#
    // We must not render elements nested more than 100 elements deep:
    if (depth >= 100) return const TextSpan();

    if (node is dom.Element &&
        ignoredHtmlTags.contains(node.localName?.toLowerCase())) {
      return const TextSpan();
    }

    // This is a text node or not permitted node, so we render it as text:
    if (node is! dom.Element || !allowedHtmlTags.contains(node.localName)) {
      var text = node.text ?? '';
      // Single linebreak nodes between Elements are ignored:
      if (text == '\n') text = '';

      return LinkifySpan(
        text: text,
        options: const LinkifyOptions(humanize: false),
        linkStyle: linkStyle,
        onOpen: onOpen,
      );
    }

    // #Pangea
    double fontSize = this.fontSize;
    if (isPracticeMode) {
      fontSize =
          (overlayController != null && overlayController!.maxWidth > 600
              ? Theme.of(context).textTheme.titleLarge?.fontSize
              : Theme.of(context).textTheme.bodyLarge?.fontSize) ??
          this.fontSize;
    }

    final existingStyle = textStyle
        .merge(_messageTextStyle)
        .copyWith(fontSize: fontSize);

    final underlineColor = pangeaMessageEvent!.ownMessage
        ? Theme.of(context).colorScheme.onPrimary.withAlpha(200)
        : Theme.of(context).colorScheme.primary.withAlpha(200);

    final practiceMode = overlayController?.practiceController.practiceMode;
    // Pangea#

    switch (node.localName) {
      // #Pangea
      case 'token':
        final token = getToken(
          node.attributes['offset'] ?? '',
          int.tryParse(node.attributes['offset'] ?? '') ?? 0,
          int.tryParse(node.attributes['length'] ?? '') ?? 0,
        );

        final selected = token != null && overlayController != null
            ? overlayController!.isTokenSelected(token)
            : false;

        final highlighted = token != null && overlayController != null
            ? overlayController!.isTokenHighlighted(token)
            : false;

        final isNew = token != null && _newTokens.contains(token.text);
        final isFirstNewToken =
            isNew &&
            controller.chatController?.buttonEventID == event.eventId &&
            _newTokens.first == token.text;
        final showShimmer =
            !InstructionsEnum.shimmerNewToken.isToggledOff &&
            !isPracticeMode &&
            isFirstNewToken;

        final isVocabHighlight =
            token != null && _vocabMatcher.matchedTokens.contains(token);

        final tokenWidth = _renderer.tokenTextWidthForContainer(
          node.text,
          Theme.of(context).colorScheme.primary.withAlpha(200),
          existingStyle,
          fontSize,
          // Sizes boxes that live inside the token's own WidgetSpan, which is
          // unscaled — the placeholder scales the whole subtree.
          TextScaler.noScaling,
        );

        final tokenTargetKey = !useTokenKeys
            ? null
            : isPracticeMode
            ? token?.practiceModeTargetKey(event.eventId)
            : overlayController != null
            ? token?.overlayTargetKey(event.eventId)
            : isAnalyticsExample
            ? token?.analyticsExampleTargetKey(event.eventId)
            : token?.baseTargetKey(event.eventId);

        final layerLinkAndKey = tokenTargetKey != null
            ? MatrixState.pAnyState.layerLinkAndKey(tokenTargetKey)
            : null;

        return WidgetSpan(
          alignment: isPracticeMode
              ? PlaceholderAlignment.bottom
              : PlaceholderAlignment.middle,
          child: MediaQuery.withNoTextScaling(
            child: Column(
              children: [
                if (token != null &&
                    overlayController != null &&
                    !isPracticeMode)
                  TokenEmojiButton(
                    token: token,
                    enabled: token.lemma.saveVocab,
                    targetId: overlayController!.tokenEmojiPopupKey(token),
                    selectModeNotifier: overlayController!.selectedMode,
                    onTap: () =>
                        overlayController!.onClickOverlayMessageToken(token),
                    textColor: textColor,
                  ),
                if (isPracticeMode &&
                    token != null &&
                    overlayController != null)
                  TokenPracticeButton(
                    token: token,
                    controller: overlayController!.practiceController,
                    textStyle: existingStyle,
                    width: tokenWidth,
                    textColor: textColor,
                  ),
                CompositedTransformTarget(
                  link: layerLinkAndKey?.link ?? LayerLink(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: onClick != null && token != null
                        ? () => onClick?.call(token)
                        : null,
                    // One MouseRegion per token: HoverBuilder carries the
                    // cursor and the overlay target key, replacing the
                    // second wrapper region (issue #8426).
                    child: HoverBuilder(
                      key: layerLinkAndKey?.key,
                      cursor: SystemMouseCursors.click,
                      builder: (context, hovered) {
                        final underlineTextWidget = UnderlineText(
                          text: node.text.trim(),
                          style: existingStyle,
                          linkStyle: linkStyle,
                          textDirection: pangeaMessageEvent?.textDirection,
                          strutStyle: _isRightToLeft
                              ? _rtlStrut(existingStyle)
                              : null,
                          underlineColor: TokenRenderingUtil.underlineColor(
                            context,
                            underlineColor,
                            selected: selected,
                            highlighted: highlighted,
                            isNew: isNew,
                            practiceMode: isPracticeMode,
                            hovered: hovered,
                          ),
                        );
                        return ShimmerBackground(
                          enabled: showShimmer,
                          borderRadius: BorderRadius.circular(4.0),
                          child: TokenRenderingUtil.vocabHighlight(
                            highlight: isVocabHighlight,
                            child: underlineTextWidget,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (isPracticeMode &&
                    token != null &&
                    overlayController != null)
                  ListenableBuilder(
                    listenable: overlayController!.practiceController,
                    builder: (context, _) => AnimatedSize(
                      duration: const Duration(
                        milliseconds: AppConfig.overlayAnimationDuration,
                      ),
                      curve: Curves.easeOut,
                      child: SizedBox(
                        height: practiceMode != MessagePracticeMode.noneSelected
                            ? 4.0
                            : 0.0,
                        width: tokenWidth,
                      ),
                    ),
                  ),
              ],
              // ),
            ),
          ),
        );
      // Pangea#
      case 'br':
        return const TextSpan(text: '\n');
      case 'a':
        final href = node.attributes['href'];
        if (href == null) continue block;
        final matrixId = node.attributes['href']
            ?.parseIdentifierIntoParts()
            ?.primaryIdentifier;
        if (matrixId != null) {
          if (matrixId.sigil == '@') {
            final user = room.unsafeGetUserFromMemoryOrFallback(matrixId);
            return WidgetSpan(
              // #Pangea
              alignment: .middle,
              // Pangea#
              child: MediaQuery.withNoTextScaling(
                child: MatrixPill(
                  key: Key('user_pill_$matrixId'),
                  name: user.localizedDisplayname(L10n.of(context)),
                  avatar: user.avatarUrl,
                  uri: href,
                  outerContext: context,
                  fontSize: fontSize,
                  color: linkStyle.color,
                  // #Pangea
                  userId: user.id,
                  // Pangea#
                ),
              ),
            );
          }
          if (matrixId.sigil == '#' || matrixId.sigil == '!') {
            final room = matrixId.sigil == '!'
                ? this.room.client.getRoomById(matrixId)
                : this.room.client.getRoomByAlias(matrixId);
            return WidgetSpan(
              // #Pangea
              alignment: .middle,
              // Pangea#
              child: MediaQuery.withNoTextScaling(
                child: MatrixPill(
                  name:
                      room?.getLocalizedDisplayname(
                        MatrixLocals(L10n.of(context)),
                      ) ??
                      matrixId,
                  avatar: room?.avatar,
                  uri: href,
                  outerContext: context,
                  fontSize: fontSize,
                  color: linkStyle.color,
                ),
              ),
            );
          }
        }
        return WidgetSpan(
          child: Tooltip(
            message: href,
            child: InkWell(
              splashColor: Colors.transparent,
              onTap: () => UrlLauncher(context, href, node.text).launchUrl(),
              child: Text.rich(
                textScaler: TextScaler.noScaling,
                TextSpan(
                  children: _renderWithLineBreaks(
                    node.nodes,
                    context,
                    // #Pangea
                    textStyle.merge(linkStyle.copyWith(height: 1.25)),
                    // Pangea#
                    depth: depth,
                  ),
                  style: linkStyle,
                ),
                style: const TextStyle(height: 1.25),
              ),
            ),
          ),
        );
      case 'li':
        if (!{'ol', 'ul'}.contains(node.parent?.localName)) {
          continue block;
        }
        final eventId = this.eventId;

        final isCheckbox = node.className == 'task-list-item';
        final checkboxIndex = isCheckbox
            ? node.rootElement
                      .getElementsByClassName('task-list-item')
                      .indexOf(node) +
                  1
            : null;
        final checkedByReaction = !isCheckbox
            ? null
            : checkboxCheckedEvents?.firstWhereOrNull(
                (event) => event.checkedCheckboxId == checkboxIndex,
              );
        final staticallyChecked = !isCheckbox
            ? false
            : node.children.first.attributes['checked'] == 'true';

        final markers = <InlineSpan>[
          if (!isCheckbox) ...[
            if (node.parent?.localName == 'ul')
              // #Pangea
              // const TextSpan(text: '• '),
              TextSpan(text: '• ', style: existingStyle),
            // Pangea#
            if (node.parent?.localName == 'ol')
              TextSpan(
                // #Pangea
                // text:
                //     '${(node.parent?.nodes.whereType<dom.Element>().toList().indexOf(node) ?? 0) + (int.tryParse(node.parent?.attributes['start'] ?? '1') ?? 1)}. ',
                text:
                    '${(node.parent?.nodes.whereType<dom.Element>().where((e) => e.localName != 'nontoken').toList().indexOf(node) ?? 0) + (int.tryParse(node.parent?.attributes['start'] ?? '1') ?? 1)}. ',
                style: existingStyle,
                // Pangea#
              ),
          ],
          if (node.className == 'task-list-item')
            WidgetSpan(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: SizedBox.square(
                  dimension: fontSize + 2,
                  child: CupertinoCheckbox(
                    checkColor: textColor,
                    side: BorderSide(color: textColor),
                    activeColor: textColor.withAlpha(64),
                    value: staticallyChecked || checkedByReaction != null,
                    onChanged:
                        eventId == null ||
                            checkboxIndex == null ||
                            staticallyChecked ||
                            !room.canSendDefaultMessages ||
                            (checkedByReaction != null &&
                                checkedByReaction.senderId !=
                                    room.client.userID)
                        ? null
                        : (_) => showFutureLoadingDialog(
                            context: context,
                            future: () => checkedByReaction != null
                                ? room.redactEvent(checkedByReaction.eventId)
                                : room.checkCheckbox(eventId, checkboxIndex),
                          ),
                  ),
                ),
              ),
            ),
        ];
        if (_flowsRightToLeft(node)) {
          return WidgetSpan(
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: fontSize),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    textScaler: TextScaler.noScaling,
                    TextSpan(
                      children: markers,
                      style: TextStyle(fontSize: fontSize, color: textColor),
                    ),
                  ),
                  Flexible(
                    child: _flow(
                      node,
                      context,
                      textStyle,
                      depth,
                      existingStyle,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return WidgetSpan(
          child: Padding(
            padding: EdgeInsets.only(left: fontSize),
            child: Text.rich(
              textScaler: TextScaler.noScaling,
              TextSpan(
                children: [
                  ...markers,
                  // #Pangea
                  // ..._renderWithLineBreaks(node.nodes, context, depth: depth),
                  ..._renderWithLineBreaks(
                    node.nodes,
                    context,
                    textStyle,
                    depth: depth,
                  ),
                  // Pangea#
                ],
                style: TextStyle(fontSize: fontSize, color: textColor),
              ),
            ),
          ),
        );
      case 'blockquote':
        return WidgetSpan(
          child: Container(
            padding: const EdgeInsetsDirectional.only(start: 8.0),
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: textColor, width: 5),
              ),
            ),
            child: _flowsRightToLeft(node)
                ? _flow(
                    node,
                    context,
                    textStyle.copyWith(fontStyle: FontStyle.italic),
                    depth,
                    existingStyle,
                  )
                : Text.rich(
                    textScaler: TextScaler.noScaling,
                    TextSpan(
                      children: _renderWithLineBreaks(
                        node.nodes,
                        context,
                        // #Pangea
                        textStyle.copyWith(fontStyle: FontStyle.italic),
                        // Pangea#
                        depth: depth,
                      ),
                    ),
                    style: TextStyle(
                      fontStyle: FontStyle.italic,
                      fontSize: fontSize,
                      color: textColor,
                    ),
                  ),
          ),
        );
      case 'code':
        final isInline = node.parent?.localName != 'pre';
        return WidgetSpan(
          child: Material(
            color: atomOneBackgroundColor,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: hightlightTextColor),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: isInline
                  ? const EdgeInsets.symmetric(horizontal: 4.0)
                  : const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
              // Code reads left-to-right, even in a right-to-left message.
              child: Text.rich(
                textScaler: TextScaler.noScaling,
                textDirection: TextDirection.ltr,
                TextSpan(
                  text: node.text,
                  style: const TextStyle(color: hightlightTextColor),
                ),
                selectionColor: hightlightTextColor.withAlpha(128),
              ),
            ),
          ),
        );
      case 'img':
        final mxcUrl = Uri.tryParse(node.attributes['src'] ?? '');
        if (mxcUrl == null || mxcUrl.scheme != 'mxc') {
          return TextSpan(text: node.attributes['alt']);
        }

        final width = double.tryParse(node.attributes['width'] ?? '');
        final height = double.tryParse(node.attributes['height'] ?? '');
        const defaultDimension = 64.0;
        final actualWidth = width ?? height ?? defaultDimension;
        final actualHeight = height ?? width ?? defaultDimension;

        return WidgetSpan(
          child: SizedBox(
            width: actualWidth,
            height: actualHeight,
            child: MxcImage(
              uri: mxcUrl,
              width: actualWidth,
              height: actualHeight,
              isThumbnail: (actualWidth * actualHeight) > (256 * 256),
            ),
          ),
        );
      case 'hr':
        return const WidgetSpan(child: Divider());
      case 'details':
        var obscure = true;
        return WidgetSpan(
          child: StatefulBuilder(
            builder: (context, setState) => InkWell(
              splashColor: Colors.transparent,
              onTap: () => setState(() {
                obscure = !obscure;
              }),
              child: _flowsRightToLeft(node)
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          obscure ? Icons.arrow_left : Icons.arrow_drop_down,
                          size: fontSize * 1.2,
                          color: textColor,
                        ),
                        Flexible(
                          child: obscure
                              ? _flow(
                                  node.children.firstWhere(
                                    (child) => child.localName == 'summary',
                                    orElse: () => dom.Element.tag('summary'),
                                  ),
                                  context,
                                  textStyle.merge(
                                    TextStyle(
                                      fontSize: fontSize,
                                      color: textColor,
                                    ),
                                  ),
                                  depth,
                                  existingStyle,
                                )
                              : _flow(
                                  node,
                                  context,
                                  textStyle,
                                  depth,
                                  existingStyle,
                                ),
                        ),
                      ],
                    )
                  : Text.rich(
                      textScaler: TextScaler.noScaling,
                      TextSpan(
                        children: [
                          WidgetSpan(
                            child: Icon(
                              obscure
                                  ? Icons.arrow_right
                                  : Icons.arrow_drop_down,
                              size: fontSize * 1.2,
                              color: textColor,
                            ),
                          ),
                          if (obscure)
                            ...node.nodes
                                .where(
                                  (node) =>
                                      node is dom.Element &&
                                      node.localName == 'summary',
                                )
                                .map(
                                  // #Pangea
                                  // (node) => _renderHtml(node, context, depth: depth),
                                  (node) => _renderHtml(
                                    node,
                                    context,
                                    textStyle.merge(
                                      TextStyle(
                                        fontSize: fontSize,
                                        color: textColor,
                                      ),
                                    ),
                                    depth: depth,
                                  ),
                                  // Pangea#
                                )
                          else
                            ..._renderWithLineBreaks(
                              node.nodes,
                              context,
                              // #Pangea
                              textStyle,
                              // Pangea#
                              depth: depth,
                            ),
                        ],
                      ),
                      style: TextStyle(fontSize: fontSize, color: textColor),
                    ),
            ),
          ),
        );
      case 'span':
        if (!node.attributes.containsKey('data-mx-spoiler')) {
          continue block;
        }
        var obscure = true;
        return WidgetSpan(
          child: StatefulBuilder(
            builder: (context, setState) => InkWell(
              splashColor: Colors.transparent,
              onTap: () => setState(() {
                obscure = !obscure;
              }),
              child: _flowsRightToLeft(node)
                  ? _flow(
                      node,
                      context,
                      textStyle.copyWith(
                        backgroundColor: obscure ? textColor : null,
                      ),
                      depth,
                      existingStyle,
                    )
                  : Text.rich(
                      textScaler: TextScaler.noScaling,
                      TextSpan(
                        children: _renderWithLineBreaks(
                          node.nodes,
                          context,
                          // #Pangea
                          textStyle.copyWith(
                            backgroundColor: obscure ? textColor : null,
                          ),
                          // Pangea#
                          depth: depth,
                        ),
                      ),
                      style: TextStyle(
                        fontSize: fontSize,
                        color: textColor,
                        backgroundColor: obscure ? textColor : null,
                      ),
                    ),
            ),
          ),
        );
      block:
      default:
        // #Pangea
        if (node.localName == 'nontoken' &&
            node.parent != null &&
            node.text.contains('\n')) {
          // Each line is its own inline widget, like a word, with the breaks
          // between them in the paragraph. A break inside the widget would
          // make it two lines tall beside the words on its line (#10097).
          // The lines are drawn from new nodes, which have no parent.
          return TextSpan(
            style: existingStyle,
            children: [
              for (final (i, line) in _linesOf(node).indexed) ...[
                if (i > 0) const TextSpan(text: '\n'),
                if (line.isNotEmpty)
                  _renderHtml(
                    dom.Element.tag('nontoken')..text = line,
                    context,
                    textStyle,
                    depth: depth,
                  ),
              ],
            ],
          );
        }
        final style = switch (node.localName) {
          'body' => TextStyle(fontSize: fontSize, color: textColor),
          // Text between words takes the words' style, line height included,
          // so a message keeps its line spacing when its tokens arrive and
          // its words become widgets (#10075).
          'nontoken' => existingStyle,
          'a' => linkStyle,
          'strong' => const TextStyle(fontWeight: FontWeight.bold),
          'em' || 'i' => const TextStyle(fontStyle: FontStyle.italic),
          'del' || 'strikethrough' => const TextStyle(
            decoration: TextDecoration.lineThrough,
          ),
          'u' => const TextStyle(decoration: TextDecoration.underline),
          'h1' => TextStyle(fontSize: fontSize * 1.6, height: 2),
          'h2' => TextStyle(fontSize: fontSize * 1.5, height: 2),
          'h3' => TextStyle(fontSize: fontSize * 1.4, height: 2),
          'h4' => TextStyle(fontSize: fontSize * 1.3, height: 1.75),
          'h5' => TextStyle(fontSize: fontSize * 1.2, height: 1.75),
          'h6' => TextStyle(fontSize: fontSize * 1.1, height: 1.5),
          'span' => TextStyle(
            color:
                node.attributes['color']?.hexToColor ??
                node.attributes['data-mx-color']?.hexToColor ??
                textColor,
            backgroundColor: node.attributes['data-mx-bg-color']?.hexToColor,
          ),
          'sup' => const TextStyle(fontFeatures: [FontFeature.superscripts()]),
          'sub' => const TextStyle(fontFeatures: [FontFeature.subscripts()]),
          _ => null,
        };
        return WidgetSpan(
          alignment: isPracticeMode
              ? PlaceholderAlignment.bottom
              : PlaceholderAlignment.middle,
          child: MediaQuery.withNoTextScaling(
            child: Column(
              children: [
                if (node.localName == 'nontoken' && overlayController != null)
                  // Use TokenEmojiButton to ensure consistent vertical alignment for non-token elements (e.g., emojis) in practice mode.
                  TokenEmojiButton(
                    selectModeNotifier: overlayController!.selectedMode,
                    onTap: () {},
                    enabled: false,
                    textColor: textColor,
                  ),
                _flow(
                  node,
                  context,
                  textStyle.merge(style),
                  depth,
                  existingStyle,
                ),
                if (overlayController != null)
                  ListenableBuilder(
                    listenable: overlayController!.practiceController,
                    builder: (context, _) => AnimatedSize(
                      duration: const Duration(
                        milliseconds: AppConfig.overlayAnimationDuration,
                      ),
                      curve: Curves.easeOut,
                      child: SizedBox(
                        height: practiceMode != MessagePracticeMode.noneSelected
                            ? 4.0
                            : 0.0,
                        width: 0,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      // return TextSpan(
      //   style: switch (node.localName) {
      //     'body' => TextStyle(fontSize: fontSize, color: textColor),
      //     'a' => linkStyle,
      //     'strong' => const TextStyle(fontWeight: FontWeight.bold),
      //     'em' || 'i' => const TextStyle(fontStyle: FontStyle.italic),
      //     'del' || 's' || 'strikethrough' => const TextStyle(
      //       decoration: TextDecoration.lineThrough,
      //     ),
      //     'u' => const TextStyle(decoration: TextDecoration.underline),
      //     'h1' => TextStyle(fontSize: fontSize * 1.6, height: 2),
      //     'h2' => TextStyle(fontSize: fontSize * 1.5, height: 2),
      //     'h3' => TextStyle(fontSize: fontSize * 1.4, height: 2),
      //     'h4' => TextStyle(fontSize: fontSize * 1.3, height: 1.75),
      //     'h5' => TextStyle(fontSize: fontSize * 1.2, height: 1.75),
      //     'h6' => TextStyle(fontSize: fontSize * 1.1, height: 1.5),
      //     'span' => TextStyle(
      //       color:
      //           node.attributes['color']?.hexToColor ??
      //           node.attributes['data-mx-color']?.hexToColor ??
      //           textColor,
      //       backgroundColor: node.attributes['data-mx-bg-color']?.hexToColor,
      //     ),
      //     'sup' => const TextStyle(
      //       fontFeatures: [FontFeature.superscripts()],
      //     ),
      //     'sub' => const TextStyle(fontFeatures: [FontFeature.subscripts()]),
      //     _ => null,
      //   },
      //   children: _renderWithLineBreaks(node.nodes, context, depth: depth),
      // );
      // Pangea#
    }
  }

  /// The text [node] displays, for screen readers: the parsed HTML's text
  /// without what the renderer leaves out ([ignoredHtmlTags], the `mx-reply`
  /// quote a reply carries in its body), with a line break where it breaks a
  /// line so words either side of it stay apart.
  String _displayedText(dom.Node node) {
    if (node is! dom.Element) return node.text ?? '';
    final tag = node.localName?.toLowerCase();
    if (ignoredHtmlTags.contains(tag)) return '';
    if (tag == 'br') return '\n';
    final text = node.nodes.map(_displayedText).join();
    return blockHtmlTags.contains(tag) || fullLineHtmlTag.contains(tag)
        ? '\n$text'
        : text;
  }

  @override
  Widget build(BuildContext context) {
    // #Pangea
    // final element = parser.parse(html).body ?? dom.Element.html('');
    // return Text.rich(
    //   _renderHtml(element, context),
    //   style: TextStyle(fontSize: fontSize, color: textColor),
    //   maxLines: limitHeight ? 64 : null,
    //   overflow: TextOverflow.fade,
    //   selectionColor: textColor.withAlpha(128)
    // );
    final parsed = HtmlMessageParseCache.get(
      event.eventId,
      html: html,
      tokensIdentity: _displayTokens,
      parse: () => parser.parse(_addTokenTags()).body ?? dom.Element.html(''),
    );
    // The message's own direction, not the app's: the app lays its chrome
    // out left-to-right, and a right-to-left message laid out that way sits
    // at the left of its box with its wrapped lines at the left edge
    // (#10075).
    return Directionality(
      textDirection:
          pangeaMessageEvent?.textDirection ?? Directionality.of(context),
      child: WholeTextSemantics(
        text: _displayedText(parsed).trim(),
        textInButtons:
            (tokens?.isNotEmpty ?? false) &&
            (onClick != null || overlayController != null),
        child: GestureDetector(
          // Null (instead of a no-op) when there is neither a toolbar to open nor
          // an open overlay to shield, so the tap falls through to the host's own
          // tap handler (the analytics example-message chips wrap this in an
          // InkWell that opens the toolbar overlay themselves).
          onTap: overlayController != null || controller.chatController != null
              ? () {
                  if (overlayController == null) {
                    controller.chatController?.showToolbar(
                      pangeaMessageEvent?.event ?? event,
                      pangeaMessageEvent: pangeaMessageEvent,
                      nextEvent: nextEvent,
                      prevEvent: prevEvent,
                    );
                  }
                }
              : null,
          child: Text.rich(
            _renderHtml(
              parsed,
              context,
              TextStyle(fontSize: fontSize, color: textColor),
            ),
            style: TextStyle(fontSize: fontSize, color: textColor),
            maxLines: limitHeight ? 64 : null,
            overflow: TextOverflow.clip,
            selectionColor: textColor.withAlpha(128),
          ),
        ),
      ),
    );
  }
}

/// Reports its child's width rounded up to a whole pixel, as a paragraph of
/// text does. The selected message's toolbar copy is given the width the chat
/// bubble measured, and that width comes back a few millionths of a pixel
/// narrower; without the slack, [_flow]'s [Wrap] moves its last word to a new
/// line in a box sized for one line less, and the word is cut off (#10075).
class _WholePixelWidth extends SingleChildRenderObjectWidget {
  const _WholePixelWidth({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWholePixelWidth();
}

class _RenderWholePixelWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) =>
      super.computeMinIntrinsicWidth(height).ceilToDouble();

  @override
  double computeMaxIntrinsicWidth(double height) =>
      super.computeMaxIntrinsicWidth(height).ceilToDouble();

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final size = super.computeDryLayout(constraints);
    return constraints.constrain(Size(size.width.ceilToDouble(), size.height));
  }

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(
      Size(child.size.width.ceilToDouble(), child.size.height),
    );
  }
}

class MatrixPill extends StatelessWidget {
  final String name;
  final BuildContext outerContext;
  final Uri? avatar;
  final String uri;
  final double? fontSize;
  final Color? color;
  // #Pangea
  final String? userId;
  // Pangea#

  const MatrixPill({
    super.key,
    required this.name,
    required this.outerContext,
    this.avatar,
    required this.uri,
    required this.fontSize,
    required this.color,
    // #Pangea
    this.userId,
    // Pangea#
  });

  Future<void> _onTap() async {
    final userId = this.userId;
    if (userId == null) {
      UrlLauncher(outerContext, uri).launchUrl();
      return;
    }

    bool noProfileWarning = false;
    Profile profile;
    try {
      profile = await Matrix.of(
        outerContext,
      ).client.getProfileFromUserId(userId);
    } catch (_) {
      noProfileWarning = true;
      profile = Profile(userId: userId, displayName: name, avatarUrl: avatar);
    }
    if (!outerContext.mounted) return;

    await UserDialog.show(
      context: outerContext,
      profile: profile,
      noProfileWarning: noProfileWarning,
      // From the router, NOT `GoRouterState.of` — the message toolbar renders
      // its own copy of the message in an `OverlayEntry`, so a pill in a
      // selected message has no `ModalRoute` above it and this read threw.
      // The throw landed after the `await` above, so the pill did nothing at
      // all rather than reporting an error (#8622).
      uri: GoRouter.of(outerContext).routeInformationProvider.value.uri,
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      splashColor: Colors.transparent,
      // #Pangea
      // onTap: UrlLauncher(outerContext, uri).launchUrl,
      onTap: _onTap,
      // Pangea#
      // #Pangea
      child: RichText(
        textScaler: MediaQuery.textScalerOf(context),
        text: TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Avatar(
                mxContent: avatar,
                name: name,
                size: 16,
                userId: userId,
              ),
            ),
            const WidgetSpan(child: SizedBox(width: 6)),
            TextSpan(
              text: name,
              style: TextStyle(
                color: color,
                decorationColor: color,
                decoration: TextDecoration.underline,
                fontSize: fontSize,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
      // child: Text.rich(
      //   TextSpan(
      //     children: [
      //       WidgetSpan(
      //         child: Padding(
      //           padding: const EdgeInsets.only(right: 4.0),
      //           child: Avatar(mxContent: avatar, name: name, size: 16),
      //         ),
      //       ),
      //       TextSpan(
      //         text: name,
      //         style: TextStyle(
      //           color: color,
      //           decorationColor: color,
      //           decoration: TextDecoration.underline,
      //           fontSize: fontSize,
      //           height: 1.25,
      //         ),
      //       ),
      //     ],
      //   ),
      // ),
      // Pangea#
    );
  }
}

extension on String {
  Color? get hexToColor {
    var hexCode = this;
    if (hexCode.startsWith('#')) hexCode = hexCode.substring(1);
    if (hexCode.length == 6) hexCode = 'FF$hexCode';
    final colorValue = int.tryParse(hexCode, radix: 16);
    return colorValue == null ? null : Color(colorValue);
  }
}

extension on dom.Element {
  dom.Element get rootElement => parent?.rootElement ?? this;
}
