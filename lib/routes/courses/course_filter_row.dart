import 'package:flutter/material.dart';

import 'package:fluffychat/routes/courses/course_level_filter.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The course lists' filter row: the language filter (or the name search
/// that replaces it), the level menu and the search toggle.
///
/// The level menu takes its label's full width, so on a narrow panel, at a
/// large text size or in a language with a long "All levels", it would
/// squeeze the language name into a one-letter column. When the language
/// filter would be left too little room, the level menu drops to its own
/// line, where its label may wrap (#9409).
class CourseFilterRow extends StatelessWidget {
  /// Room the language filter needs at 1x text for a short language name,
  /// and the part of it that does not grow with text (padding and arrow).
  static const double _languageTextWidth = 90.0;
  static const double _languageFixedWidth = 64.0;

  /// The level pill around its label: padding and arrow.
  static const double _pillChromeWidth = 48.0;
  static const double _searchToggleWidth = 48.0;
  static const double _spacing = 8.0;

  final Widget languageOrSearch;
  final LanguageLevelTypeEnum? level;
  final ValueChanged<LanguageLevelTypeEnum?> onLevelChanged;
  final Widget searchToggle;

  const CourseFilterRow({
    super.key,
    required this.languageOrSearch,
    required this.level,
    required this.onLevelChanged,
    required this.searchToggle,
  });

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    // Sized from the widest label the pill can show, not the one it shows
    // now: a pick that moved the row between one line and two would rebuild
    // the pill and drop the focus its closing menu hands back (#8724).
    var labelWidth = 0.0;
    for (final level in [null, ...LanguageLevelTypeEnum.values]) {
      final painter = TextPainter(
        text: TextSpan(
          text: CourseLevelFilter.labelFor(context, level),
          style: DefaultTextStyle.of(context).style,
        ),
        textDirection: Directionality.of(context),
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      if (painter.width > labelWidth) labelWidth = painter.width;
      painter.dispose();
    }
    final pillWidth = labelWidth + _pillChromeWidth;
    final languageWidth =
        _languageTextWidth * textScaler.scale(1) + _languageFixedWidth;

    return LayoutBuilder(
      builder: (context, constraints) {
        final oneLine =
            constraints.maxWidth >=
            languageWidth + pillWidth + _searchToggleWidth + 2 * _spacing;
        if (oneLine) {
          return Row(
            spacing: _spacing,
            children: [
              Expanded(child: languageOrSearch),
              CourseLevelFilter(value: level, onChanged: onLevelChanged),
              searchToggle,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: _spacing,
          children: [
            Row(
              spacing: _spacing / 2,
              children: [
                Expanded(child: languageOrSearch),
                searchToggle,
              ],
            ),
            CourseLevelFilter(
              value: level,
              onChanged: onLevelChanged,
              wrapLabel: true,
            ),
          ],
        );
      },
    );
  }
}
