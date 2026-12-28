import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/filter_dropdown_pill.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';

/// The world-map filter row: one dropdown-pill per category (Level, Party size,
/// Status), each defaulting to "All …" (no narrowing) and set via its dropdown
/// rather than toggled — plus a trailing reset control that appears whenever any
/// pill differs from that default, i.e. whenever any is off "All"
/// (world-map-search.instructions.md, "Filters"). Presentational: it renders
/// [filter]
/// and reports intent through the
/// callbacks; the controller owns the state. Language is deliberately NOT a pill
/// (it is fixed by the learner's settings).
class WorldMapFilterBar extends StatelessWidget {
  final WorldMapFilter filter;

  /// Set the Level to exactly one CEFR level (null = All levels), Party size
  /// (null = All players), or Status (null = All statuses); [onReset] restores
  /// every pill at once.
  final ValueChanged<LanguageLevelTypeEnum?> onSetLevel;
  final ValueChanged<int?> onSetPartySize;
  final ValueChanged<ActivityPinState?> onSetStatus;
  final VoidCallback onReset;

  /// Anchor the pills to the right of the scroll viewport
  final bool reverse;

  const WorldMapFilterBar({
    super.key,
    required this.filter,
    required this.onSetLevel,
    required this.onSetPartySize,
    required this.onSetStatus,
    required this.onReset,
    this.reverse = false,
  });

  /// The CEFR levels offered — Pre-A1 through C2. Picking one filters to exactly
  /// that level (not a band).
  static const _levelOptions = [
    LanguageLevelTypeEnum.preA1,
    LanguageLevelTypeEnum.a1,
    LanguageLevelTypeEnum.a2,
    LanguageLevelTypeEnum.b1,
    LanguageLevelTypeEnum.b2,
    LanguageLevelTypeEnum.c1,
    LanguageLevelTypeEnum.c2,
  ];

  /// Status options in display order (world-map.instructions.md): Available,
  /// Ongoing, Open to Join, Waiting, Completed.
  static const _statusOptions = [
    ActivityPinState.available,
    ActivityPinState.ongoingActive,
    ActivityPinState.joinable,
    ActivityPinState.ongoingPending,
    ActivityPinState.inProgress,
  ];

  String _statusLabel(BuildContext context, ActivityPinState s) {
    final l10n = L10n.of(context);
    return switch (s) {
      ActivityPinState.available => l10n.mapStatusAvailable,
      ActivityPinState.ongoingActive => l10n.mapStatusOngoing,
      ActivityPinState.joinable => l10n.mapStatusOpenToJoin,
      ActivityPinState.ongoingPending => l10n.mapStatusWaiting,
      ActivityPinState.inProgress => l10n.mapFilterCompleted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final level = filter.cefrLevel;
    const groups = Icon(Icons.groups);

    final levelEntries = <FilterMenuEntry>[
      FilterMenuEntry(
        label: l10n.mapFilterAllLevels,
        selected: filter.cefrFilter.isEmpty,
        onSelected: () => onSetLevel(null),
      ),
      for (final lvl in _levelOptions)
        FilterMenuEntry(
          label: lvl.title(context),
          selected: level == lvl,
          onSelected: () => onSetLevel(lvl),
        ),
    ];

    final partyEntries = <FilterMenuEntry>[
      FilterMenuEntry(
        label: l10n.mapFilterAllPlayers,
        selected: filter.partySize == null,
        onSelected: () => onSetPartySize(null),
      ),
      for (final p in WorldMapFilter.partySizeOptions)
        FilterMenuEntry(
          label: l10n.mapFilterPlayerCount(p),
          selected: filter.partySize == p,
          onSelected: () => onSetPartySize(p),
        ),
    ];

    final statusEntries = <FilterMenuEntry>[
      FilterMenuEntry(
        label: l10n.mapFilterAllStatuses,
        selected: filter.status == null,
        onSelected: () => onSetStatus(null),
      ),
      for (final s in _statusOptions)
        FilterMenuEntry(
          label: _statusLabel(context, s),
          selected: filter.status == s,
          onSelected: () => onSetStatus(s),
          icon: s.icon,
        ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: reverse,
      child: Row(
        children: [
          FilterDropdownPill(
            label: level == null ? l10n.mapFilterAllLevels : level.shortLabel,
            active: filter.cefrFilter.isNotEmpty,
            entries: levelEntries,
          ),
          const SizedBox(width: 6),
          FilterDropdownPill(
            label: filter.partySize == null
                ? l10n.mapFilterAllPlayers
                : '${filter.partySize}',
            icon: groups,
            active: filter.partySize != null,
            entries: partyEntries,
          ),
          const SizedBox(width: 6),
          FilterDropdownPill(
            label: filter.status == null
                ? l10n.mapFilterAllStatuses
                : _statusLabel(context, filter.status!),
            icon: filter.status != null ? Icon(filter.status!.icon) : null,
            active: filter.status != null,
            entries: statusEntries,
          ),
          // Reset lives at the END of the row, styled like an off/white pill;
          // it appears only when a filter differs from its default.
          if (filter.canReset) ...[
            const SizedBox(width: 6),
            IconButton(
              icon: const Icon(Icons.refresh),
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              tooltip: l10n.mapFilterReset,
              onPressed: onReset,
              style: IconButton.styleFrom(
                backgroundColor: scheme.surface,
                foregroundColor: scheme.onSurfaceVariant,
                side: BorderSide(color: scheme.outlineVariant),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
