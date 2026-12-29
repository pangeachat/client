import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_badge.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/world/compact_count.dart';
import 'package:fluffychat/routes/world/level_up_badge_celebration.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/user_cluster_view_model.dart';
import 'package:fluffychat/routes/world/user_cluster_view_model_builder.dart';
import 'package:fluffychat/routes/world/xp_border_painter.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import 'package:fluffychat/widgets/users/level_ribbon.dart';

/// The persistent top-right cluster over the world map (world_v2): the user's
/// avatar wrapped in a clockwise XP ring (gray track that fills gold toward the
/// next level), a gold "powerups" pill of three tappable trackers (Sessions /
/// Grammar / Vocabulary) with the level medal overhanging its base, and the
/// active L2 flag below. Tapping a tracker opens that metric's analytics docked
/// on the right; the avatar opens profile/settings; the level medal opens the
/// level tab; the flag opens learning settings. All data is client-side (see
/// analytics-system.instructions.md); the cluster listens to the analytics
/// update streams so counts/level/XP stay live. Look follows Figma
/// `AvatarLangFlags` (12935:46894). See routing.instructions.md.
class WorldUserCluster extends StatelessWidget {
  const WorldUserCluster({super.key});

  /// The cluster's width while every tracker's count fits under its icon: its
  /// powerups pill, the widest of its rows, at its narrowest. A wider count or
  /// a running practice timer widens the pill by that overhang, which
  /// [compactCount] keeps to a few px. The shell reserves this width at the
  /// right edge ([WorkspaceShell.clusterGutter]).
  static const double minWidth = _PowerupsPill.minWidth;

  @override
  Widget build(BuildContext context) {
    // Which analytics panel is open — chrome-level derivation from the URL, so
    // the tracker whose panel is showing stays highlighted (#7977). Read here
    // (not below) so the plain-values internals stay route-free and testable.
    final selectedTab = activeAnalyticsTabFor(GoRouterState.of(context).uri);
    return UserClusterViewModelBuilder(
      builder: (context, viewModel) => WorldUserClusterInternal(
        viewModel: viewModel,
        selectedTab: selectedTab,
      ),
    );
  }
}

class WorldUserClusterInternal extends StatelessWidget {
  final UserClusterViewModel viewModel;

  /// The analytics metric whose panel is open, highlighted in the pill; null
  /// when none is open ([activeAnalyticsTabFor]).
  final ProgressIndicatorEnum? selectedTab;

  /// Builds the language chip in place of [ClusterLanguageFlag]; tests inject
  /// a plain stand-in because the real chip loads a network SVG whose async
  /// parse throws into the test zone.
  final Widget Function(LanguageModel language, VoidCallback onTap)?
  flagBuilder;

  const WorldUserClusterInternal({
    super.key,
    required this.viewModel,
    this.selectedTab,
    this.flagBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: viewModel.languageStream,
      builder: (context, _) {
        final l2 = viewModel.userL2;
        return Semantics(
          label: L10n.of(context).analyticsAndSettingsLabel,
          sortKey: WorkspaceOrder.cluster.sortKey,
          container: true,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            // The avatar, the pill and the chip are marked as drawn over the
            // map one by one, not the whole column: beside the avatar and the
            // chip, both narrower than the pill, the map shows and takes taps,
            // so the map's cards and mid pins may sit there (#10319).
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                MapPinObstacle(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      viewModel.avatarUrl,
                      viewModel.displayName,
                    ]),
                    builder: (context, _) => ClusterAvatar(
                      avatarUrl: viewModel.avatarUrl.value,
                      name: viewModel.displayName.value,
                      onTap: () => viewModel.openProfile(context),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                MapPinObstacle(
                  child: _PowerupsPill(
                    viewModel: viewModel,
                    selectedTab: selectedTab,
                  ),
                ),
                if (l2 != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: MapPinObstacle(
                      child:
                          flagBuilder?.call(
                            l2,
                            () => viewModel.openLearningSettings(context),
                          ) ??
                          ClusterLanguageFlag(
                            language: l2,
                            onTap: () =>
                                viewModel.openLearningSettings(context),
                          ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The circular user avatar at the top of the cluster. Opens profile/settings.
/// Public (not `_`-prefixed) and its size overridable so [WorldAnalyticsBar] —
/// the mobile single-column rendering of this same cluster
/// (routing.instructions.md, "Single-column analytics nav bar") — can reuse it
/// verbatim (including at the collapsed bar's smaller size) rather than
/// duplicating the avatar + tooltip + semantics wiring. This is the one
/// mechanical visibility change made to this file for that reuse; no behavior
/// changed for the cluster's own usage (the default matches the old fixed
/// `_size`).
class ClusterAvatar extends StatelessWidget {
  final Uri? avatarUrl;
  final String? name;
  final VoidCallback onTap;
  final double size;

  const ClusterAvatar({
    required this.avatarUrl,
    required this.name,
    required this.onTap,
    this.size = _defaultSize,
    super.key,
  });

  static const double _defaultSize = 56.0;

  @override
  Widget build(BuildContext context) {
    final label = L10n.of(context).settings;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: label,
        // The target below already names this control; without this the
        // Tooltip's own message is announced too, doubling the accessible name
        // ("Account Account"). See accessibility.instructions.md.
        excludeFromSemantics: true,
        child: FocusRingTapTarget(
          onTap: onTap,
          shape: const CircleBorder(),
          label: label,
          child: Avatar(
            mxContent: avatarUrl,
            name: name,
            size: size,
            showPresence: false,
          ),
        ),
      ),
    );
  }
}

/// The gold "powerups" pill: a white inner stack of the three trackers with the
/// level medal overhanging its base. Follows Figma `AvatarLangFlags`.
class _PowerupsPill extends StatelessWidget {
  final UserClusterViewModel viewModel;
  final ProgressIndicatorEnum? selectedTab;
  const _PowerupsPill({required this.viewModel, this.selectedTab});

  static const double _xpStroke = 5.0;
  static const double _innerRadius = 20.0;

  /// The white field's inset around the trackers.
  static const double _fieldPadding = 4.0;

  /// The XP ring and the field's inset on each side of the narrowest tracker.
  static const double minWidth =
      2 * (_xpStroke + XpBorderPainter.trackExtra + _fieldPadding) +
      ClusterTrackerButton.minWidth;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: viewModel.constructUpdateStream,
      builder: (context, _) {
        final vocab = viewModel.numVocabConstructs;
        final grammar = viewModel.numGrammarConstruct;
        // While analytics load, the pill shimmers over placeholders: zero
        // counts and level 1. Every control in it is named as loading
        // instead, so a screen reader never speaks them (#10014).
        final loading = viewModel.isAnalyticsInitializing;

        final content = FutureBuilder<DerivedAnalyticsDataModel>(
          future: viewModel.derivedAnalyticsData,
          builder: (context, snapshot) {
            final derived =
                snapshot.data ?? viewModel.cachedDerivedAnalyticsData;
            final level = derived?.level ?? 1;
            final progress = (derived?.levelProgress ?? 0.0).clamp(0.0, 1.0);

            return Stack(
              alignment: Alignment.bottomCenter,
              // The medal's level-up celebration paints just outside the
              // pill's bounds (badge pulse + chip); don't clip it.
              clipBehavior: Clip.none,
              children: [
                // The pill's frame IS the XP ring: an opaque track that fills gold
                // clockwise from the bottom-center (where the level medal sits) toward
                // the next level. The trackers sit on a white field inside it; there is
                // no solid gold fill — the only gold is the XP progress.
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomPaint(
                      painter: XpBorderPainter(
                        progress: progress,
                        trackColor: XpBorderPainter.trackColorFor(
                          Theme.of(context),
                        ),
                        progressColor: XpBorderPainter.arcColorFor(
                          Theme.of(context),
                        ),
                        stroke: _xpStroke,
                        innerRadius: _innerRadius,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(
                          _xpStroke + XpBorderPainter.trackExtra,
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(_innerRadius),
                          ),
                          clipBehavior: Clip.antiAlias,
                          padding: const EdgeInsets.all(_fieldPadding),
                          child: Material(
                            type: MaterialType.transparency,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StreamBuilder(
                                  stream: viewModel.starsUpdateStream,
                                  builder: (context, _) {
                                    final stars = viewModel.starsEarned;
                                    return ClusterTrackerButton(
                                      indicator: ProgressIndicatorEnum.stars,
                                      count: stars,
                                      loading:
                                          loading || viewModel.starsLoading,
                                      selected:
                                          selectedTab ==
                                          ProgressIndicatorEnum.stars,
                                      onTap: () => viewModel.openAnalytics(
                                        context,
                                        AnalyticsPanelTab.sessions,
                                      ),
                                    );
                                  },
                                ),
                                ClusterTrackerButton(
                                  indicator: ProgressIndicatorEnum.morphsUsed,
                                  count: grammar,
                                  loading: loading,
                                  selected:
                                      selectedTab ==
                                      ProgressIndicatorEnum.morphsUsed,
                                  onTap: () => viewModel.openAnalytics(
                                    context,
                                    AnalyticsPanelTab.grammar,
                                  ),
                                ),
                                ClusterTrackerButton(
                                  indicator: ProgressIndicatorEnum.wordsUsed,
                                  tutorialTargetId:
                                      TutorialTargetIds.analyticsVocabTracker,
                                  count: vocab,
                                  loading: loading,
                                  selected:
                                      selectedTab ==
                                      ProgressIndicatorEnum.wordsUsed,
                                  onTap: () => viewModel.openAnalytics(
                                    context,
                                    AnalyticsPanelTab.vocab,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: 30),
                  ],
                ),
                Positioned(
                  bottom: 0,
                  child: Material(
                    type: MaterialType.transparency,
                    child: LevelUpBadgeCelebration(
                      levelUpdates: viewModel.levelUpdates,
                      child: ClusterLevelMedal(
                        level: level,
                        loading: loading,
                        selected: selectedTab == ProgressIndicatorEnum.level,
                        onTap: () => viewModel.openLevel(context),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );

        return loading
            ? Shimmer.fromColors(
                baseColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
                highlightColor: Theme.of(context).colorScheme.surface,
                child: content,
              )
            : content;
      },
    );
  }
}

/// One tracker in the powerups pill: a dark icon over its count, on the white
/// inner field. Tapping opens that metric's analytics tab. Public so
/// [WorldAnalyticsBar] can lay the same three trackers out horizontally.
/// The displayed count abbreviates above 999 ([compactCount]) so the pill
/// never grows into the right column's card; the semantics label carries the
/// exact count.
class ClusterTrackerButton extends StatefulWidget {
  final ProgressIndicatorEnum indicator;
  final int count;
  final VoidCallback onTap;

  /// Whether this tracker's analytics panel is the one currently open — then it
  /// wears a persistent highlight (a sticky version of its hover wash) so the
  /// pill shows what is on screen (#7977). Ignored while a live practice badge
  /// occupies the tracker.
  final bool selected;

  /// Sizing knobs so the narrow analytics bar can render the compact variant
  /// (the Figma mobile pill); web keeps these defaults.
  final double horizontalPadding;
  final double iconSize;
  final double fontSize;

  /// Registers this tracker as a tutorial spotlight target. Shares its id
  /// between the wide cluster and the narrow analytics bar — only one is ever
  /// mounted.
  final String? tutorialTargetId;

  /// The count is still on its way: it shimmers in place of a number that
  /// would read as zero (#9559).
  final bool loading;

  const ClusterTrackerButton({
    required this.indicator,
    required this.count,
    required this.onTap,
    this.selected = false,
    this.horizontalPadding = _defaultHorizontalPadding,
    this.iconSize = _defaultIconSize,
    this.fontSize = 16,
    this.tutorialTargetId,
    this.loading = false,
    super.key,
  });

  static const double _defaultHorizontalPadding = 16.0;
  static const double _defaultIconSize = 24.0;

  /// A default-size tracker's width while its count fits under its icon.
  static const double minWidth =
      2 * _defaultHorizontalPadding + _defaultIconSize;

  @override
  State<ClusterTrackerButton> createState() => _ClusterTrackerButtonState();
}

class _ClusterTrackerButtonState extends State<ClusterTrackerButton> {
  /// The tap target, the hover and open-panel fills, and the focus ring all
  /// share this geometry.
  static const OutlinedBorder _shape = StadiumBorder();

  ProgressIndicatorEnum get indicator => widget.indicator;
  int get count => widget.count;
  VoidCallback get onTap => widget.onTap;
  bool get selected => widget.selected;
  double get horizontalPadding => widget.horizontalPadding;
  double get iconSize => widget.iconSize;
  double get fontSize => widget.fontSize;

  /// Hover feedback for the live-practice badge: the fill brightens to full
  /// opacity (the gold ink highlight is suppressed there — a translucent gold
  /// wash over solid primary read as no feedback at all).
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    // While this section has a live background practice session, the tracker
    // wears the practice badge (icon + running timer) and its tap RESUMES the
    // session instead of opening analytics (gated in the view model). See
    // routing.instructions.md § Practice is a persistent background session.
    return TutorialTarget(
      targetId: widget.tutorialTargetId,
      child: ListenableBuilder(
        listenable: PracticeSessionHolder.instance,
        builder: (context, _) {
          final holder = PracticeSessionHolder.instance;
          final tracksPractice =
              indicator == ProgressIndicatorEnum.wordsUsed ||
              indicator == ProgressIndicatorEnum.morphsUsed;
          final liveSessionStart =
              tracksPractice && holder.liveType == indicator.constructType
              ? holder.current?.sessionController.session?.startedAt
              : null;

          final countLabel = widget.loading
              ? L10n.of(context).loadingPleaseWait
              : '$count';
          final semanticsLabel = liveSessionStart != null
              ? '${indicator.tooltip(context)}: $countLabel — '
                    '${L10n.of(context).practice}'
              : '${indicator.tooltip(context)}: $countLabel';

          return Tooltip(
            message: liveSessionStart != null
                ? L10n.of(context).practice
                : indicator.tooltip(context),
            // The target below carries the full "<stat>: <count>" name;
            // exclude the Tooltip so it isn't announced twice ("Stars Stars: 0").
            excludeFromSemantics: true,
            child: FocusRingTapTarget(
              onTap: onTap,
              shape: _shape,
              // The exact count — assistive tech is never given the
              // abbreviation.
              label: semanticsLabel,
              // Outside the stadium: the live badge's primary fill is within
              // 1.6:1 of the gold ring, the surface around it is not (#8880).
              ringStrokeAlign: BorderSide.strokeAlignOutside,
              onHover: (h) => setState(() => _hovered = h),
              hoverColor: liveSessionStart != null
                  ? Colors.transparent
                  : Theme.of(context).pangea.goldFixedDim.withAlpha(50),
              // While a session is live the badge takes the button's place:
              // ONE stadium fill on exactly the hover-highlight geometry
              // (same shape, same padded bounds), practice icon over the
              // running timer inside it. Painted as INK (not a Container) so
              // Material's press splash renders on top of the fill — the same
              // white flash the sibling trackers give.
              child: Ink(
                decoration: liveSessionStart != null
                    ? ShapeDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(
                          alpha: _hovered ? 1.0 : 0.75,
                        ),
                        shape: _shape,
                      )
                    // Open-panel highlight: a persistent version of the hover
                    // wash on the same padded geometry, so the tracker whose
                    // analytics is showing stays lit (#7977).
                    : selected
                    ? ShapeDecoration(
                        color: Theme.of(
                          context,
                        ).pangea.goldFixedDim.withAlpha(50),
                        shape: _shape,
                      )
                    : null,
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: 9,
                ),
                child: liveSessionStart != null
                    ? PracticeSessionBadge(
                        startedAt: liveSessionStart,
                        iconSize: iconSize,
                        fontSize: fontSize,
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(indicator.icon, size: iconSize),
                          const SizedBox(height: 3),
                          _TrackerCount(
                            text: compactCount(count),
                            fontSize: fontSize,
                            loading: widget.loading,
                          ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The gold level shield overhanging the powerups pill (opens the level tab).
/// Public so [WorldAnalyticsBar] can place it at the bar's left end.
///
/// Unlike the trackers, the medal shows hover and the open Level panel in
/// **its own gold** ([PangeaColors.goldHighlight]) rather than behind
/// itself: the trackers' circular wash sat gold-on-gold under a solid gold
/// shield and read as a stray circle instead of feedback (#8067).
class ClusterLevelMedal extends StatefulWidget {
  final int level;
  final VoidCallback onTap;

  /// Whether the Level analytics tab is open — then the shield stays in its
  /// deepened gold, the sticky counterpart of hover (#7977, #8067).
  final bool selected;

  /// Analytics are still loading, so [level] is a placeholder under the
  /// pill's shimmer: the medal is named as loading instead (#10014).
  final bool loading;

  const ClusterLevelMedal({
    required this.level,
    required this.onTap,
    this.selected = false,
    this.loading = false,
    super.key,
  });

  /// The name and tooltip of a level control: this medal, and the narrow
  /// bar's [HexLevelBadge]. While [loading], it says so in the trackers'
  /// `<stat>: <count>` form instead of naming the placeholder level.
  static String label(L10n l10n, {required int level, required bool loading}) =>
      loading
      ? '${l10n.level}: ${l10n.loadingPleaseWait}'
      : '${l10n.level} $level';

  @override
  State<ClusterLevelMedal> createState() => _ClusterLevelMedalState();
}

class _ClusterLevelMedalState extends State<ClusterLevelMedal> {
  bool _hovered = false;

  /// Room around the shield for the two-tone ring, which sits outside it.
  static const double _ringClearance = 2 * FocusRingTapTarget.ringWidth;

  static Path _shieldOutline(Rect rect) =>
      LevelRibbon.shieldPath(rect.deflate(_ringClearance));

  @override
  Widget build(BuildContext context) {
    final label = ClusterLevelMedal.label(
      L10n.of(context),
      level: widget.level,
      loading: widget.loading,
    );
    final lit = _hovered || widget.selected;
    return Tooltip(
      message: label,
      // The target names this; exclude the Tooltip to avoid "Level 2 Level 2".
      excludeFromSemantics: true,
      child: FocusRingTapTarget(
        onTap: widget.onTap,
        label: label,
        onHover: (hovered) => setState(() => _hovered = hovered),
        // No wash behind the shield — the shield's own gold carries hover
        // (#8067).
        hoverColor: Colors.transparent,
        // The ring traces the shield rather than circling it (#8067), and is
        // two-tone because it crosses the XP ring and the map, where the gold
        // ring measures 1.0 to 2.9:1 (#9114).
        shape: const PathBorder(outline: _shieldOutline),
        twoToneRing: true,
        ringStrokeAlign: BorderSide.strokeAlignOutside,
        child: Padding(
          padding: const EdgeInsets.all(_ringClearance),
          child: LevelRibbon(
            height: 44,
            level: widget.level,
            color: lit ? Theme.of(context).pangea.goldHighlight : null,
          ),
        ),
      ),
    );
  }
}

/// The active L2 indicator below the powerups pill (Figma `Flags`). Shows the
/// language's flag SVG ([LanguageModel.svgUrl]) when it has a usable locale
/// (e.g. `es-ES` → Spanish flag), with the uppercased language code (e.g. `ES`)
/// overlaid on top for at-a-glance identification. When there is no usable
/// locale, or the SVG fails to load, the code is shown on its own; a white
/// outline keeps it legible over any flag. Gated on
/// [LanguageModel.shouldShowFlag], the same rule the language pickers use.
/// Tapping it opens the learning settings page.
///
/// Public (not `_`-prefixed) and its size overridable so [WorldAnalyticsBar]
/// can reuse it at the "slightly smaller than web" size the mobile chrome
/// calls for (routing.instructions.md, "Single-column analytics nav bar") without
/// duplicating the flag/outline/tooltip logic.
class ClusterLanguageFlag extends StatelessWidget {
  final LanguageModel language;
  final VoidCallback onTap;
  final double width;
  final double height;
  final double fontSize;

  const ClusterLanguageFlag({
    required this.language,
    required this.onTap,
    this.width = _defaultWidth,
    this.height = _defaultHeight,
    this.fontSize = _defaultFontSize,
    super.key,
  });

  static const double _defaultWidth = 52.0;
  static const double _defaultHeight = 36.0;
  static const double _defaultFontSize = 18.0;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: l10n.learningSettings,
        // The target below names this (language + settings); exclude the
        // Tooltip so its message isn't appended again.
        excludeFromSemantics: true,
        // InkWell hit-tests its whole rect, so the entire chip is tappable —
        // not just the painted glyphs / flag pixels.
        child: FocusRingTapTarget(
          onTap: onTap,
          // The chip's own outer rounding (its radius + borderWidth).
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8.0),
          ),
          label: '${language.getDisplayName(l10n)}, ${l10n.learningSettings}',
          child: LanguageFlagChip(
            language: language,
            langCode: language.langCode,
            width: width,
            height: height,
            fontSize: fontSize,
          ),
        ),
      ),
    );
  }
}

/// A tracker's number, or — while it is [loading] — a shimmering block the
/// same size, so the pill neither shows a false zero nor shifts when the
/// number lands.
class _TrackerCount extends StatelessWidget {
  final String text;
  final double fontSize;
  final bool loading;

  const _TrackerCount({
    required this.text,
    required this.fontSize,
    required this.loading,
  });

  @override
  Widget build(BuildContext context) {
    final count = Text(
      text,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.1,
        fontWeight: FontWeight.w600,
      ),
    );
    if (!loading) return count;
    final scheme = Theme.of(context).colorScheme;
    return Shimmer.fromColors(
      baseColor: scheme.surfaceContainerHighest,
      highlightColor: scheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: const BorderRadius.all(Radius.circular(4.0)),
        ),
        child: Opacity(opacity: 0.0, child: count),
      ),
    );
  }
}
