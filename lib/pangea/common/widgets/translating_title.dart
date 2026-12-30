import 'dart:math';

import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';

/// An activity's title or a Can-Do's statement. While [translating], the text
/// is still the original and its translation is on its way: the text shimmers
/// and a translate icon ends it, on the lines the title takes without one. A
/// title with no room for the icon is cut short to make it. A learner who
/// asked for reduced motion gets the icon alone.
class TranslatingTitle extends StatefulWidget {
  final String title;
  final bool translating;
  final TextStyle? style;
  final TextAlign? textAlign;

  /// Null for as many lines as the title takes.
  final int? maxLines;

  /// Drawn after the title, in its line where they fit, and never part of the
  /// shimmer.
  final List<Widget> trailing;

  /// Whether a screen reader announces the wait as it begins. Off by default: a
  /// course shows one on every card.
  final bool announced;

  const TranslatingTitle(
    this.title, {
    required this.translating,
    this.maxLines,
    this.trailing = const [],
    this.style,
    this.textAlign,
    this.announced = false,
    super.key,
  });

  @override
  State<TranslatingTitle> createState() => _TranslatingTitleState();
}

class _TranslatingTitleState extends State<TranslatingTitle>
    with ReduceMotionState {
  /// How far the resting text fades toward the surface, so the passing
  /// highlight, at the title's full colour, shows. It stays readable.
  static const double _fade = 0.35;

  static const double _iconGap = 4.0;

  /// Measured positions carry float rounding, most of all right to left.
  static const double _rounding = 0.5;

  /// The title as it fits with the icon after it, and the lines it takes:
  /// those of the title alone. An ellipsis of [Text]'s own would drop the icon
  /// with the words it cuts.
  (String, int) _fitted(BuildContext context, TextStyle style, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final fontSize = style.fontSize ?? kDefaultFontSize;
    final scale = scaler.scale(fontSize) / fontSize;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: scaler,
      locale: Localizations.maybeLocaleOf(context),
      maxLines: widget.maxLines,
    );
    // What [Text] draws with: the reader's own bold and spacing settings.
    final measured = style.copyWith(
      fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    );

    painter
      ..text = TextSpan(text: widget.title, style: measured)
      ..layout(maxWidth: width);
    final taken = max(1, painter.computeLineMetrics().length);
    final lines = min(taken, widget.maxLines ?? taken);

    bool fits(String title) {
      painter
        ..text = TextSpan(
          text: title,
          style: measured,
          children: const [WidgetSpan(child: SizedBox.shrink())],
        )
        ..maxLines = lines
        ..setPlaceholderDimensions([
          PlaceholderDimensions(
            size: Size(fontSize + _iconGap, fontSize) * scale,
            alignment: PlaceholderAlignment.middle,
          ),
        ])
        ..layout(maxWidth: width);
      if (painter.didExceedMaxLines) return false;
      // With wide letter spacing a line can count as fitting while the icon
      // hangs over its end.
      final icon = painter.inlinePlaceholderBoxes?.lastOrNull;
      return icon != null &&
          icon.left >= -_rounding &&
          icon.right <= width + _rounding;
    }

    var title = widget.title;
    if (!fits(title)) {
      final letters = title.characters;
      String cut(int length) => '${letters.take(length).string.trimRight()}…';
      var kept = 0;
      var over = letters.length;
      while (over - kept > 1) {
        final middle = (kept + over) ~/ 2;
        fits(cut(middle)) ? kept = middle : over = middle;
      }
      // Too narrow for even the ellipsis: the icon stands alone.
      title = kept > 0 || fits(cut(0)) ? cut(kept) : '';
    }
    painter.dispose();
    return (title, lines);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.translating) {
      return Text.rich(
        TextSpan(text: widget.title, children: _trailing(shown: true)),
        style: widget.style,
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final color = style.color ?? scheme.onSurface;
    final label = '${widget.title}, ${L10n.of(context).translatingLabel}';
    final still = reduceMotion;

    /// The title and icon in [ink], with [trailing] after them, there or only
    /// its room.
    Widget layer(
      (String, int) fitted, {
      required Color ink,
      required bool withTrailing,
      String? semanticsLabel,
    }) => Text.rich(
      TextSpan(
        text: fitted.$1,
        semanticsLabel: semanticsLabel,
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: _iconGap),
              child: Icon(Icons.translate, size: style.fontSize, color: ink),
            ),
          ),
          ..._trailing(shown: withTrailing),
        ],
      ),
      style: (widget.style ?? const TextStyle()).copyWith(color: ink),
      textAlign: widget.textAlign,
      maxLines: widget.trailing.isEmpty ? fitted.$2 : null,
    );

    Widget shimmering(Widget child) => still
        ? child
        : Shimmer.fromColors(
            baseColor: Color.lerp(color, scheme.surface, _fade)!,
            highlightColor: color,
            child: child,
          );

    final text = LayoutBuilder(
      builder: (context, constraints) {
        final fitted = _fitted(context, style, constraints.maxWidth);
        if (widget.trailing.isEmpty) {
          return shimmering(layer(fitted, ink: color, withTrailing: false));
        }
        // The shimmer recolours all it covers, so the trailing widgets are
        // drawn over it, by a copy of the same lines with unseen text.
        return Stack(
          children: [
            ExcludeSemantics(
              child: shimmering(layer(fitted, ink: color, withTrailing: false)),
            ),
            layer(
              fitted,
              ink: Colors.transparent,
              withTrailing: true,
              semanticsLabel: label,
            ),
          ],
        );
      },
    );
    if (widget.trailing.isNotEmpty) return text;

    return Semantics(
      container: widget.announced,
      liveRegion: widget.announced,
      label: label,
      excludeSemantics: true,
      child: text,
    );
  }

  List<InlineSpan> _trailing({required bool shown}) => [
    for (final widget in widget.trailing)
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Visibility.maintain(visible: shown, child: widget),
      ),
  ];
}
