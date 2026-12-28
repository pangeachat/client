import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';

class GrammarConstructExample extends StatelessWidget {
  /// Marks the bolded span in [GrammarTag.example].
  static const String _boldMarker = '**';

  final GrammarTag tag;

  /// The language [tag]'s example is recorded in, which a screen reader reads
  /// it in. Null or unknown leaves the example unmarked.
  final String? langCode;
  final TextStyle? textStyle;
  final TextStyle exampleStyle;
  const GrammarConstructExample({
    super.key,
    required this.tag,
    required this.langCode,
    this.textStyle,
    this.exampleStyle = const TextStyle(fontWeight: FontWeight.w700),
  });

  @override
  Widget build(BuildContext context) {
    final textStyle =
        this.textStyle ??
        Theme.of(context).textTheme.bodyLarge ??
        DefaultTextStyle.of(context).style;
    final exampleStyle = textStyle.merge(this.exampleStyle);

    final List<InlineSpan> children = [];
    final List<String> split = tag.example.split(_boldMarker);
    for (int i = 0; i < split.length; i++) {
      final text = split[i];
      if (i % 2 == 0) {
        children.add(TextSpan(text: text, style: textStyle));
      } else {
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            // A WidgetSpan child is already scaled by the placeholder it
            // sits in; scaling its text here too squares the device text
            // size (#7719).
            child: MediaQuery.withNoTextScaling(
              child: UnderlineText(
                text: text,
                style: exampleStyle,
                gap: 3,
                underlineColor: exampleStyle.color,
              ),
            ),
          ),
        );
      }
    }

    // The bolded span is a widget of its own, so the paragraph's semantics are
    // one piece per span, joined with line breaks that are not on screen. The
    // sentence is named once instead, as a node with nothing inside it: the web
    // engine writes such a name into the page, where VoiceOver reads it in its
    // own language (#10337).
    return LanguageSemantics(
      langCode: langCode,
      child: Semantics(
        label: tag.example.replaceAll(_boldMarker, ''),
        child: ExcludeSemantics(
          child: RichText(
            textScaler: MediaQuery.textScalerOf(context),
            text: TextSpan(children: children),
          ),
        ),
      ),
    );
  }
}
