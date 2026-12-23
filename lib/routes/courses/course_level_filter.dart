import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/filter_dropdown_pill.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The course lists' level filter (#9409): the same dropdown pill as the world
/// map's Level filter, beside the language filter. Picking a level shows
/// exactly that level; null is every level.
class CourseLevelFilter extends StatelessWidget {
  final LanguageLevelTypeEnum? value;
  final ValueChanged<LanguageLevelTypeEnum?> onChanged;

  /// See [FilterDropdownPill.wrapLabel].
  final bool wrapLabel;

  const CourseLevelFilter({
    super.key,
    required this.value,
    required this.onChanged,
    this.wrapLabel = false,
  });

  /// What the pill reads for [value]: the level's short code, or "All
  /// levels".
  static String labelFor(BuildContext context, LanguageLevelTypeEnum? value) =>
      value == null ? L10n.of(context).mapFilterAllLevels : value.shortLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final value = this.value;
    final label = labelFor(context, value);
    return FilterDropdownPill(
      label: label,
      semanticLabel: '${l10n.cefrLevelLabel}: $label',
      active: value != null,
      variant: FilterDropdownPillVariant.field,
      wrapLabel: wrapLabel,
      entries: [
        FilterMenuEntry(
          label: l10n.mapFilterAllLevels,
          selected: value == null,
          onSelected: () => onChanged(null),
        ),
        for (final level in LanguageLevelTypeEnum.values)
          FilterMenuEntry(
            label: level.title(context),
            selected: value == level,
            onSelected: () => onChanged(level),
          ),
      ],
    );
  }
}
