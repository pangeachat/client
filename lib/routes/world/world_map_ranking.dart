import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/world_map_pin_budget.dart';

/// The displayed colour-state of a world-map activity pin. Declared
/// lowest-precedence first so `state.index` is the precedence ladder
/// (available < inProgress < joinable < ongoingPending < ongoingActive): when
/// more than one applies the higher one wins the colour. There is no locked
/// state — progression only ranks, never gates (#7186). See
/// world-map.instructions.md ("Pin state").
enum ActivityPinState {
  /// Playable, nothing live and no stars yet — the default. Light brand.
  available,

  /// The learner has a saved session of the activity and has no live session
  /// — their trail. Renders as the fixed-size completed stamp; partial
  /// progress is never shown. Gold.
  inProgress,

  /// An open, live session the learner can join (someone else's) — the map's
  /// preferred unit. Green.
  joinable,

  /// The learner holds a role in a live session, but the room doesn't yet have
  /// enough people for the chat to have started (Ongoing/Pending). Dark brand
  /// purple, hourglass icon.
  ongoingPending,

  /// The learner holds a role in a live session whose roster is full — the
  /// chat has started (Ongoing/Active). Dark brand purple, chat icon.
  ongoingActive;

  /// True for either Ongoing sub-state (world-map.instructions.md, "Pin
  /// state").
  bool get isOngoing =>
      this == ActivityPinState.ongoingPending ||
      this == ActivityPinState.ongoingActive;

  /// True for any live-session state (Ongoing or Joinable) — replaces the old
  /// `state == joined || state == joinable` checks now that Ongoing is two
  /// values.
  bool get isLive => isOngoing || this == ActivityPinState.joinable;

  /// The pin body colour — also the card's frame and state pill. Each live
  /// and resting state has its own role on [PangeaColors] (#9559), so it
  /// doesn't follow the app colour the learner picks. See
  /// world-map.instructions.md ("Pin state").
  Color bodyColor(BuildContext context) {
    final colors = Theme.of(context).pangea;
    return switch (this) {
      ActivityPinState.joinable => colors.activityOpen,
      ActivityPinState.ongoingPending ||
      ActivityPinState.ongoingActive => colors.activityOngoing,
      ActivityPinState.inProgress => colors.goldFixedDim,
      ActivityPinState.available => colors.activityAvailable,
    };
  }

  /// Ink for the icon and text drawn on [bodyColor].
  Color onBodyColor(BuildContext context) {
    final colors = Theme.of(context).pangea;
    return switch (this) {
      ActivityPinState.joinable => colors.onActivityOpen,
      ActivityPinState.ongoingPending ||
      ActivityPinState.ongoingActive => colors.onActivityOngoing,
      ActivityPinState.inProgress => colors.onGoldFixed,
      ActivityPinState.available => colors.onActivityAvailable,
    };
  }

  String label(L10n l10n) => switch (this) {
    ActivityPinState.ongoingPending => l10n.ongoingPendingLabel,
    ActivityPinState.ongoingActive => l10n.ongoing,
    ActivityPinState.joinable => l10n.joinableLabel,
    ActivityPinState.inProgress => l10n.inProgressLabel,
    ActivityPinState.available => l10n.availableLabel,
  };

  /// The glyph for this state — the single source of truth for the status
  /// iconography, shared by the map pin, the status filter, the activity
  /// suggestion card, and the start-page CTA row. `inProgress` (Completed) is a
  /// check, the played stamp's mark — a star is a Mission (#9559); the pin
  /// renders it as its stamp rather than a glyph, so the pin's mid-glyph
  /// suppresses it (see `world_map_state_dot.dart`).
  IconData get icon => switch (this) {
    ActivityPinState.available => Icons.add,
    ActivityPinState.inProgress => Icons.check_circle_outline,
    ActivityPinState.joinable => Icons.meeting_room,
    ActivityPinState.ongoingPending => Icons.hourglass_bottom,
    ActivityPinState.ongoingActive => Icons.chat_bubble_outline,
  };

  /// The accent used for a large card's border / foreground — the state hue.
  Color accent(BuildContext context) => bodyColor(context);

  /// The label colour: the state hue as a TEXT tone, never the fill's tone.
  ///
  /// Wherever this colour is a large card's TEXT it sits on
  /// `colorScheme.surface`, and the raw seed purple the pins once used measured
  /// 4.2:1 over that surface in BOTH themes — under WCAG AA's 4.5:1 for the
  /// card's 13px/14px type, which is what made the dark card's title unreadable
  /// (#8968). `colorScheme.primary` is the same brand hue tonally retuned for
  /// the surface behind it, so it clears AA in both directions (10.97:1 dark,
  /// 6.14:1 light) from one expression. The joinable pin's fill green is a
  /// fill tone that carries white, not a text tone (4.0:1 on the dark
  /// surface), so its label reads the success text tone (6.1:1 light, 10.9:1
  /// dark); the completed star's label likewise reads the gold text tone.
  ///
  /// Not the same colour as the card's border, which stays the state hue via
  /// [bodyColor] so card and pin still read as one state
  /// (world-map.instructions.md, "Pin state").
  Color labelColor(BuildContext context) => switch (this) {
    ActivityPinState.available ||
    ActivityPinState.ongoingPending ||
    ActivityPinState.ongoingActive => Theme.of(context).colorScheme.primary,
    ActivityPinState.joinable => Theme.of(context).pangea.success,
    ActivityPinState.inProgress => Theme.of(context).pangea.gold,
  };
}

/// The visual weight a pin renders at, filled from the top of the score. The
/// pixel sizes live in [PinSize] (world_map_pin_budget.dart) so every pin-density
/// knob sits in one tunable file.
enum PinTier {
  small,
  mid,
  large;

  double dotHeight(ActivityPinState state) => switch (this) {
    PinTier.small => PinSize.smallDiameter,
    PinTier.mid => PinSize.midDiameter + PinSize.midPointHeight,
    PinTier.large =>
      // An activity card's box: the card, its tail and the focus gutter.
      kMapActivityCards
          ? PinSize.mapCardBox.height
          : switch (state) {
              ActivityPinState.joinable ||
              ActivityPinState.ongoingPending => PinSize.largeHeightJoinable,
              _ => PinSize.largeHeight,
            },
  };

  double get dotWidth => switch (this) {
    PinTier.small => PinSize.smallDiameter,
    PinTier.mid => PinSize.midDiameter,
    PinTier.large =>
      kMapActivityCards ? PinSize.mapCardBox.width : PinSize.largeWidth,
  };

  /// Whether a pin at this tier in [state] renders as a plain **dot** — the
  /// small-tier circle, or the completed trail star that replaces a coloured
  /// body at any tier — rather than a mid teardrop or a large card. A dot
  /// anchors at its centre and takes the padded [markerBox].
  bool isDot(ActivityPinState state) =>
      this == PinTier.small || state == ActivityPinState.inProgress;

  /// The flutter_map marker box for a pin at this tier: the tier's own size for
  /// a teardrop or card, but a [PinSize.dotTouchTarget] square for a dot
  /// ([isDot]) — painted at [PinSize.smallDiameter] / the star diameters, far
  /// under a comfortable touch target — so the whole box is tappable while the
  /// painted dot is unchanged and stays centred on its anchor (#7688). Also what
  /// `WorldMapDot` sizes itself to, so the widget and its marker always agree.
  Size markerBox(ActivityPinState state) => isDot(state)
      ? const Size.square(PinSize.dotTouchTarget)
      : Size(dotWidth, dotHeight(state));
}

/// Live signals for one activity derived from Matrix room state: its live-session
/// colour [state] (only ever `joinable`, `ongoingPending`, or `ongoingActive`
/// here — the `inProgress` / `available` states are layered downstream from the
/// learner's stars), a 0..1 [completionFraction] (stars earned toward the
/// activity's total; feeds the `−0.5·completed` ranking term at `>= 1.0`),
/// whether an open session has been [pinged], and a 0..1 [recency] (newest open
/// session first).
class PinSignals {
  final ActivityPinState state;
  final double completionFraction;
  final bool pinged;
  final double recency;
  const PinSignals({
    this.state = ActivityPinState.available,
    this.completionFraction = 0,
    this.pinged = false,
    this.recency = 0,
  });

  /// The learner has a full star row on this activity — the `completed`
  /// ranking term, and what the course page's Activities row drops.
  bool get isCompleted => completionFraction >= 1.0;
}

/// The ranking outcome for the pins currently in view: [ordered] is the
/// prioritised, trail-reserved candidate list, truncated to the total on-screen
/// cap `N` (large + mid + small). The geometric placement passes
/// ([placeLargeCards], [placeMidPins]) consume [heavyCandidates] through
/// [splitTiers] to decide which large cards and mid pins actually fit on
/// screen; the [largeIds] / [midIds] getters give the static split by the
/// budgets alone. No rotation — a static ranking.
///
/// Ranking's one tier rule is the per-objective diversity cap
/// ([heavyEligibleIds]). Otherwise `mid` fills by score after the focused pin,
/// and the sole large-tier rule left — the completed trail star is never a
/// large card (`available`/`joinable`/`ongoing` all are) — needs each pin's
/// resolved display state, which only the view holds, so it is applied
/// downstream in [placeLargeCards] via the `largeEligibleIds` the view computes
/// (world-map.instructions.md, "Priority matrix").
class RankingResult {
  /// The pins that draw, after the trail reservation, truncated to the total
  /// cap `N` (large + mid + small): the focused pin first, then the
  /// highest-scored pins within the per-objective diversity cap, enough to fill
  /// the card and mid slots ([largeBudget] + [midBudget]), then every other pin
  /// by score. So a pin past the cap never pushes a would-be card or mid pin
  /// off the map. The view also draws the tutorial's pin, which may fall
  /// outside this list.
  final List<String> ordered;

  /// The ids within the per-objective diversity cap, the focused pin counted
  /// first: the ones that may take a heavy tier (large or mid). A pin in
  /// [ordered] past the cap draws as a dot.
  final Set<String> heavyEligibleIds;
  final int largeBudget;
  final int midBudget;
  final int smallBudget;

  const RankingResult({
    required this.ordered,
    required this.heavyEligibleIds,
    this.largeBudget = 3,
    this.midBudget = 10,
    this.smallBudget = 0,
  });

  /// [ordered] narrowed to the pins that may take a heavy tier, in the same
  /// order: the candidates for the large and mid placement passes.
  List<String> get heavyCandidates => [
    for (final id in ordered)
      if (heavyEligibleIds.contains(id)) id,
  ];

  /// Splits [ordered] into tiers. [placeLarge] picks the large cards from the
  /// heavy candidates, and [placeMid] picks the mid pins from the heavy
  /// candidates the cards left, given the cards it must stay clear of (the
  /// view's geometric passes, [placeLargeCards] and [placeMidPins]). Every
  /// other pin in [ordered] is a dot, so a pin placement rejects, or one past
  /// the diversity cap, is demoted and never hidden (#10315).
  PinTierSplit splitTiers({
    required List<String> Function(List<String> candidates) placeLarge,
    required Set<String> Function(List<String> candidates, Set<String> largeIds)
    placeMid,
  }) {
    final heavy = heavyCandidates;
    final largeIds = placeLarge(heavy).toSet();
    final midIds = placeMid([
      for (final id in heavy)
        if (!largeIds.contains(id)) id,
    ], largeIds);
    return PinTierSplit(
      largeIds: largeIds,
      midIds: midIds,
      smallIds: {
        for (final id in ordered)
          if (!largeIds.contains(id) && !midIds.contains(id)) id,
      },
    );
  }

  /// The static top-[largeBudget] slice, budget-split only, with no geometry.
  /// Large-tier eligibility (the completed trail star is never large) is
  /// applied by the view, which alone resolves each pin's display state — see
  /// [placeLargeCards].
  List<String> get largeIds => heavyCandidates.take(largeBudget).toList();

  /// The [midBudget] candidates after the large slice. Mid has no eligibility
  /// gate beyond the diversity cap: it fills by score, after the focused pin.
  Set<String> get midIds =>
      heavyCandidates.skip(largeBudget).take(midBudget).toSet();
}

/// The drawn pins of one view split into tiers ([RankingResult.splitTiers]).
class PinTierSplit {
  final Set<String> largeIds;
  final Set<String> midIds;
  final Set<String> smallIds;

  const PinTierSplit({
    required this.largeIds,
    required this.midIds,
    required this.smallIds,
  });
}

/// The drawn pins in keyboard and screen-reader order: cards, mid pins, then
/// dots, each tier in the ranking's order ([rankedIds])
/// (world-map.instructions.md, "Keyboard access"). A drawn pin missing from
/// the ranking, such as the tutorial's pin, goes last in its tier.
List<QuestActivityCard> keyboardPinOrder({
  required Iterable<QuestActivityCard> drawn,
  required Map<String, PinTier> tierOf,
  required List<String> rankedIds,
}) {
  final rankOf = {for (var i = 0; i < rankedIds.length; i++) rankedIds[i]: i};
  int weight(QuestActivityCard c) => switch (tierOf[c.activityId]) {
    PinTier.large => 0,
    PinTier.mid => 1,
    _ => 2,
  };
  int rank(QuestActivityCard c) => rankOf[c.activityId] ?? rankOf.length;
  return drawn.toList()..sort((a, b) {
    final byWeight = weight(a).compareTo(weight(b));
    if (byWeight != 0) return byWeight;
    final byRank = rank(a).compareTo(rank(b));
    // activityId tiebreaker: List.sort is unstable.
    return byRank != 0 ? byRank : a.activityId.compareTo(b.activityId);
  });
}

/// The one activity the world tutorial points the learner at, or null when
/// nothing on the map qualifies.
///
/// **Two roles, always — this is a hard gate, not a preference.** The bot fills
/// exactly one seat, so a two-role activity is the ONLY kind a learner with
/// nobody else around can actually start; anything else strands them on a start
/// page waiting for humans who are not coming. The same reasoning already
/// demotes 3+ role activities on a new learner's map
/// ([isMultiPersonFirstMap]) — here it excludes them outright, because the
/// tutorial is choosing on the learner's behalf and telling them to tap it. An
/// unknown role count is excluded too: it cannot be confirmed to be two.
///
/// Among those, deliberately blunt: the **first** placed activity at the
/// **lowest** level, preferring one that is plainly **available** over a live
/// session someone else is running or a trail star the learner already
/// finished. No level matching against the learner and no keyword — the step
/// exists to teach what an activity IS, so the easiest possible one wins, and a
/// rule with nothing to tune cannot quietly stop matching.
///
/// State, unlike the role count, is a **preference**: a map whose only two-role
/// activities are live sessions still yields a starter. An activity with no CEFR
/// sorts last — unknown is not evidence of "easy".
///
/// Ties break on input order, so the answer is stable for a given pin list
/// (`List.sort` is not stable on its own, hence the index carried through).
QuestActivityCard? pickStarterActivity({
  required List<QuestActivityCard> candidates,
  required ActivityPinState Function(QuestActivityCard) stateOf,
}) {
  final placed = <({QuestActivityCard card, int index})>[
    for (final (index, card) in candidates.indexed)
      if (card.point != null && card.roleCount == 2) (card: card, index: index),
  ];
  if (placed.isEmpty) return null;

  int levelRank(QuestActivityCard card) {
    final cefr = card.cefr;
    if (cefr == null || cefr.isEmpty) return 1 << 20;
    return LanguageLevelTypeEnum.fromString(cefr).storageInt;
  }

  // 0 for available, 1 for anything else — the whole of the state preference.
  int stateRank(QuestActivityCard card) =>
      stateOf(card) == ActivityPinState.available ? 0 : 1;

  placed.sort((a, b) {
    final byState = stateRank(a.card).compareTo(stateRank(b.card));
    if (byState != 0) return byState;
    final byLevel = levelRank(a.card).compareTo(levelRank(b.card));
    if (byLevel != 0) return byLevel;
    return a.index.compareTo(b.index);
  });
  return placed.first.card;
}

/// The relevance band (0..2) for a pin: the next-Mission gradient when the pin
/// sits in one of the learner's in-scope quests, else a plain L2/level-fit floor
/// kept below the in-quest gradient (foreign 0, in-L2 level-appropriate
/// objective-bearing 1.0, other in-L2 0.5). See world-map.instructions.md.
double relevanceBand(
  QuestActivityCard pin, {
  required String? userL2,
  required LanguageLevelTypeEnum? userCefr,
  required ProgressionResolution progression,
}) {
  final gradient = progression.missionGradient(pin.learningObjectiveRefs);
  if (gradient > 0) return gradient;
  final isGlobal = userL2 != null && pin.l2.isNotEmpty && pin.l2 != userL2;
  if (isGlobal) return 0;
  final levelOk = _cefrAtOrBelow(pin.cefr, userCefr);
  if (levelOk && pin.learningObjectiveRefs.isNotEmpty) return 1.0;
  return 0.5;
}

bool _cefrAtOrBelow(String? cefr, LanguageLevelTypeEnum? userCefr) {
  if (userCefr == null) return true;
  if (cefr == null || cefr.isEmpty) return true;
  return LanguageLevelTypeEnum.fromString(cefr).storageInt <=
      userCefr.storageInt;
}

/// Weight of the `multi_person_first_map` penalty (#7435). Large but finite —
/// enough to sink a 3+ role activity below the band ceiling (2) so it recedes to
/// the small-dot tail on a new learner's first map, but a deprioritize, not a
/// gate. A hand-set lever like the rest of the weights (world-map.instructions.md).
const double kMultiPersonFirstMapPenalty = 2.0;

/// Weight of the `dismissed` penalty (#7207/#7245): the learner X'd this
/// activity's large card within the dismissal TTL. Deliberately the same
/// magnitude as `finished` — both mean "demote, keep on the map" — and small
/// enough that it can't push a pin below the render cap `N`. The penalty alone
/// cannot keep a competition-free top scorer out of the large tier, so
/// dismissal is *also* a large-tier eligibility rule in the placement pass
/// ([placeLargeCards]'s `dismissedIds`), like the live-session heavy-tier gate.
/// The eligibility rule alone would not do either: it keeps the pin out of the
/// large tier but would not sink it within the mid/small ordering. With no
/// memory of the X at all, the next re-rank would promote the card straight
/// back and the X would do nothing.
const double kDismissedPenalty = 0.5;

/// Rating-count threshold below which an activity counts as NEW (#7993): it
/// takes the TOP of the ratings range (+[kRatingWeight]), and the start page's
/// rating meter shows NEW for it — new content gets the benefit of the doubt,
/// not a cold-start penalty. A hand-set lever (world-map.instructions.md).
const int kNewRatingThreshold = 1;

/// Magnitude of the `ratings` term in [pinScore]: the term spans
/// −[kRatingWeight]…+[kRatingWeight] (world-map.instructions.md).
const double kRatingWeight = 2.0;

/// True when this activity has too few ratings to score on them — the start
/// page's `ActivityRatingMeter` shows NEW and [ratingsTerm] gives it the top
/// of the range. A pin shows no badge.
bool isNewActivity(int? ratingCount) =>
    (ratingCount ?? 0) < kNewRatingThreshold;

/// The `ratings` score term (−2…+2): linear in the aggregate up-fraction
/// (`4·avg − 2` at the default weight), except a NEW pin (fewer than
/// [kNewRatingThreshold] ratings) takes +[kRatingWeight]. Ratings only
/// reorder, never hide (world-map.instructions.md).
double ratingsTerm({double? ratingAverage, int? ratingCount}) {
  if (isNewActivity(ratingCount)) return kRatingWeight;
  final avg = (ratingAverage ?? 0.0).clamp(0.0, 1.0);
  return 2 * kRatingWeight * avg - kRatingWeight;
}

/// Weight of the `ongoingActive` state in [pinScore] — strictly above
/// [kOngoingPendingWeight] (both below the `joinable` weight of `3`, so
/// `joinable` still wins the top slot): an active chat with real history
/// should outrank a pending one contending for the same large-card slot.
const double kOngoingActiveWeight = 2.4;

/// Weight of the `ongoingPending` state in [pinScore] — see
/// [kOngoingActiveWeight].
const double kOngoingPendingWeight = 1.6;

/// True when this pin should take the `multi_person_first_map` penalty: the
/// learner has not finished an activity yet ([isNewLearner] — #7999), the
/// activity needs **3+ roles** (unstartable solo — the bot fills exactly one),
/// and it is **not** itself a live session (a joinable/ongoing 3+ session has
/// humans present, so the rationale does not apply). See
/// world-map.instructions.md (#7435). Separate from the understaffed dimming
/// (world-map.instructions.md#understaffed-pins): this term only demotes a
/// first-timer's ranking on the world map and clears after their first
/// finished activity, while the dimming is course-scoped and lasts for as long
/// as the course is short-handed.
bool isMultiPersonFirstMap({
  required int? roleCount,
  required bool isNewLearner,
  required PinSignals s,
}) => isNewLearner && (roleCount ?? 0) >= 3 && !s.state.isLive;

/// score = 3*joinable + 2.4*ongoingActive + 1.6*ongoingPending + relevance_band
/// + 0.6*pinged + 0.3*recency - 0.5*finished - 0.5*dismissed -
/// 2*multi_person_first_map + ratings. A live session is the heaviest signal: +3 if the
/// learner can join it (open, someone else's); if they are already in it
/// (ongoing), an active chat (+2.4) outweighs a still-pending one (+1.6) — real
/// history should win a contested large-card slot. `joinable` and `ongoing` are
/// mutually exclusive per pin (the state precedence picks one), so at most one
/// of the three fires. A finished activity (full star row) demotes but stays
/// visible (the trail reservation keeps it on the map), and an X-dismissed one
/// demotes the same way while its TTL runs (#7207/#7245). The multi-person term
/// deprioritizes a 3+ role activity on a new learner's first map (#7435). See
/// world-map.instructions.md.
double pinScore({
  required double band,
  required PinSignals s,
  int? roleCount,
  bool isNewLearner = false,
  bool isDismissed = false,
  double? ratingAverage,
  int? ratingCount,
}) =>
    ratingsTerm(ratingAverage: ratingAverage, ratingCount: ratingCount) +
    3 * (s.state == ActivityPinState.joinable ? 1 : 0) +
    (switch (s.state) {
      ActivityPinState.ongoingActive => kOngoingActiveWeight,
      ActivityPinState.ongoingPending => kOngoingPendingWeight,
      _ => 0.0,
    }) +
    band +
    0.6 * (s.pinged ? 1 : 0) +
    0.3 * s.recency.clamp(0.0, 1.0) -
    0.5 * (s.isCompleted ? 1 : 0) -
    kDismissedPenalty * (isDismissed ? 1 : 0) -
    kMultiPersonFirstMapPenalty *
        (isMultiPersonFirstMap(
              roleCount: roleCount,
              isNewLearner: isNewLearner,
              s: s,
            )
            ? 1
            : 0);

class _Scored {
  final QuestActivityCard pin;
  final double score;
  const _Scored(this.pin, this.score);
}

/// The most of one objective's pins that may take a heavy tier (large or mid),
/// so one objective can't monopolise the cards and mid pins
/// (world-map.instructions.md, "Priority matrix"). Its other pins draw as dots.
const int kMaxHeavyPinsPerObjective = 2;

/// The per-objective heavy-pin cap for a map: [kMaxHeavyPinsPerObjective], or
/// none on a map that [showsOneObjective] (a joined course's map, narrowed to
/// the Can-Do on show), where a cap would only leave heavy slots empty, so its
/// cards and mid pins fill by score (world-map.instructions.md, "Priority
/// matrix").
int? heavyPinCapFor({required bool showsOneObjective}) =>
    showsOneObjective ? null : kMaxHeavyPinsPerObjective;

/// Rank the in-view pins into a single candidate list
/// ([RankingResult.ordered]), truncated to the total cap `N`
/// ([largeBudget] + [midBudget] + [smallBudget]), with a trail reservation
/// ([trailBudget]) that guarantees up to that many of the `N` slots to the
/// highest-ranked in-view *progressed* activities ([progressedIds]) so a
/// learner's trail is never crowded out. Every pin competes — no state/lock gate.
///
/// [maxPerDiversityKey] caps how many of one objective's pins may take a heavy
/// tier ([RankingResult.heavyEligibleIds]); null lifts the cap. The cap demotes
/// a pin and never hides it (#10315): the first [largeBudget] + [midBudget]
/// places go to pins within the cap, and every other place of `N` fills by
/// score. The [focusedId] pin is always drawn and
/// always a heavy candidate, since a tapped pin takes a card; it counts first
/// toward its objective's cap. The caller filters to the active viewport and
/// re-runs on pan/zoom, so the budgets are per-view. The large/mid/small split
/// (and which large cards actually fit on screen) is decided downstream by
/// [RankingResult.splitTiers].
RankingResult rankPins({
  required List<QuestActivityCard> inViewPins,
  required String? userL2,
  required LanguageLevelTypeEnum? userCefr,
  required ProgressionResolution progression,
  required Map<String, PinSignals> signals,
  int largeBudget = 3,
  int midBudget = 10,
  int smallBudget = 0,
  int trailBudget = 0,
  Set<String> progressedIds = const {},
  int? maxPerDiversityKey = kMaxHeavyPinsPerObjective,
  String? focusedId,
  bool isNewLearner = false,
  Set<String> dismissedIds = const {},
}) {
  PinSignals sig(String id) => signals[id] ?? const PinSignals();

  final scored =
      inViewPins.map((p) {
        final band = relevanceBand(
          p,
          userL2: userL2,
          userCefr: userCefr,
          progression: progression,
        );
        return _Scored(
          p,
          pinScore(
            band: band,
            s: sig(p.activityId),
            roleCount: p.roleCount,
            isNewLearner: isNewLearner,
            isDismissed: dismissedIds.contains(p.activityId),
            ratingAverage: p.ratingAverage,
            ratingCount: p.ratingCount,
          ),
        );
      }).toList()..sort((a, b) {
        // activityId tiebreaker: List.sort is unstable, so without it equal-score
        // pins can swap order between settles and flip mid<->small tiers (#8136).
        final byScore = b.score.compareTo(a.score);
        return byScore != 0
            ? byScore
            : a.pin.activityId.compareTo(b.pin.activityId);
      });

  // The focused pin first, then the rest by score.
  final focusedIndex = focusedId == null
      ? -1
      : scored.indexWhere((e) => e.pin.activityId == focusedId);
  final byPriority = [
    if (focusedIndex >= 0) scored[focusedIndex],
    for (var i = 0; i < scored.length; i++)
      if (i != focusedIndex) scored[i],
  ];

  // The per-objective diversity cap: an objective's first [maxPerDiversityKey]
  // pins may take a heavy tier, the focused pin counted first, so a tapped pin
  // past the cap takes the place of its objective's lowest-scored one. The rest
  // stay in the ranking and draw as dots, since score never hides a pin
  // (world-map.instructions.md, "Priority matrix"). Splitting the heavy
  // candidates into large vs mid — and which actually fit on screen — is the
  // placement passes' job ([RankingResult.splitTiers]); ranking stays pure.
  final heavyEligibleIds = <String>{};
  final perKey = <String, int>{};
  for (final e in byPriority) {
    final refs = e.pin.learningObjectiveRefs;
    final key = refs.isNotEmpty ? refs.first : null;
    if (key != null && maxPerDiversityKey != null) {
      final count = perKey[key] ?? 0;
      if (count >= maxPerDiversityKey) continue;
      perKey[key] = count + 1;
    }
    heavyEligibleIds.add(e.pin.activityId);
  }

  // The card and mid slots are kept for capped pins: the focused pin, then the
  // highest-scored capped pins, take the first `largeBudget + midBudget`
  // places, so a pin past the cap never pushes a would-be card or mid pin off
  // the map. Every other place of `N` fills by score, capped or not
  // (world-map.instructions.md, "Priority matrix"). With no heavy slots the
  // focused pin still leads, as the head of [byPriority]. The list is not yet
  // truncated to N — the trail reservation needs the tail.
  final heavySlotIds = byPriority
      .map((e) => e.pin.activityId)
      .where(heavyEligibleIds.contains)
      .take(largeBudget + midBudget)
      .toSet();
  final ordered = _applyTrailReservation(
    ranked: [
      ...heavySlotIds,
      for (final e in byPriority)
        if (!heavySlotIds.contains(e.pin.activityId)) e.pin.activityId,
    ],
    n: largeBudget + midBudget + smallBudget,
    trailBudget: trailBudget,
    progressedIds: progressedIds,
  );

  // Beyond the diversity cap, no tier eligibility gate lives here: `mid` fills
  // by score after the focused pin, and the one surviving large-tier rule — the
  // completed trail star is never a large card — needs each pin's resolved
  // display state (which distinguishes a plain `available` pin from a completed
  // one), so the view applies it when it computes `largeEligibleIds` for
  // [placeLargeCards]. See world-map.instructions.md ("Priority matrix").
  return RankingResult(
    ordered: ordered,
    heavyEligibleIds: heavyEligibleIds,
    largeBudget: largeBudget,
    midBudget: midBudget,
    smallBudget: smallBudget,
  );
}

/// Cap [ranked] (highest priority first) to [n] slots, reserving up to
/// [trailBudget] of them for the highest-ranked progressed activities
/// ([progressedIds]) so the learner's trail is never crowded out by fresher
/// content. The reservation is *within* `N`: a reserved progressed id that
/// falls beyond `N` displaces the lowest-ranked chosen id that is not itself
/// progressed, keeping the on-screen count at `N`. The result keeps [ranked]'s
/// order. See world-map.instructions.md ("Goal Progress").
List<String> _applyTrailReservation({
  required List<String> ranked,
  required int n,
  required int trailBudget,
  required Set<String> progressedIds,
}) {
  if (ranked.length <= n) return ranked;

  final chosen = ranked.take(n).toList();
  if (trailBudget <= 0 || progressedIds.isEmpty) return chosen;

  final chosenSet = chosen.toSet();
  final reserved = ranked
      .where(progressedIds.contains)
      .take(trailBudget)
      .toList();

  for (final id in reserved) {
    if (chosenSet.contains(id)) continue;
    // Displace the lowest-ranked chosen id that isn't itself progressed, to keep
    // |chosen| == n. If every chosen id is already progressed, the trail fills
    // the view — nothing to displace.
    final victim = chosen.lastIndexWhere((c) => !progressedIds.contains(c));
    if (victim < 0) break;
    chosenSet.remove(chosen[victim]);
    chosen.removeAt(victim);
    chosenSet.add(id);
  }

  // Re-order the kept ids by [ranked]'s order.
  return ranked.where(chosenSet.contains).toList();
}

/// The outcome of the geometric placement pass: which pins render as large cards
/// this view ([largeIds] — the focused pin first, if it is a candidate, then the
/// score-ranked candidates whose card footprint fits). See
/// world-map.instructions.md ("Place" step of the pipeline).
class PlacementResult {
  final List<String> largeIds;
  const PlacementResult({required this.largeIds});
}

/// Lay the score-ordered large candidates onto real screen positions, since a
/// large card is a *box*, not a point (world-map.instructions.md, pipeline step
/// 4). Walks [orderedCandidates] top-down and admits one as large only if its
/// card footprint fits the unclaimed [safeArea] (on-screen, not under a panel)
/// and overlaps no [obstacleRects] footprint inside it (the course context bar,
/// #9291, and the controls drawn over the map, #10319), no card already placed
/// this pass, and no spot a higher-ranked pin keeps. The open pin and a live
/// session left without a card keep the spot of the lighter pin they draw as,
/// where it shows, so no lower-ranked card buries them (#10319). The [focusedId] (its
/// detail panel is open) is placed **first** when it is itself a candidate, so
/// its footprint is claimed before the rest and the others yield around it —
/// priority Focused → by score. Focus does not *force* a card: a focused pin that
/// isn't a large candidate stays a dot (with its focus ring), its content shown
/// in the detail panel. A candidate that cannot fit is skipped (it renders as its
/// dot/mid), so the large count is emergent — `min(largeBudget, what fits)`.
///
/// [screenOffsetOf] projects an id to its screen offset (null if it has no point
/// or is off the projection); injecting it keeps this geometry unit-testable
/// without a live map camera. [cardSize] is the large card's footprint; it sits
/// above the pin (the point is the card's bottom-center), matching how
/// flutter_map places an `Alignment.topCenter` marker above its point.
/// [liveSessionIds] are the candidates that are live sessions, joinable or
/// ongoing, which the caller resolves like [largeEligibleIds]. [midBudget] is
/// the budget of the mid pass ([placeMidPins]), which walks the pins the
/// cards leave in this same order, so this pass knows which mid pins it may
/// place ahead of a pin left without a card.
PlacementResult placeLargeCards({
  required List<String> orderedCandidates,
  required String? focusedId,
  required Offset? Function(String id) screenOffsetOf,
  required Size cardSize,
  required Rect safeArea,
  List<Rect> obstacleRects = const [],
  int largeBudget = 3,
  required int midBudget,
  Set<String> largeEligibleIds = const {},
  Set<String> dismissedIds = const {},
  Set<String> liveSessionIds = const {},
}) {
  // The card sits ABOVE its pin: flutter_map places an Alignment.topCenter
  // marker so its box is above the point (the point is the box's bottom-center,
  // a balloon pointing down to the location). So the footprint extends up from
  // the point, centered horizontally.
  Rect cardRectAt(Offset o) => Rect.fromLTWH(
    o.dx - cardSize.width / 2,
    o.dy - cardSize.height,
    cardSize.width,
    cardSize.height,
  );

  // The large-tier eligibility gate: [largeEligibleIds] is every in-view pin
  // whose resolved display state is `available`, `joinable`, or `ongoing` — the
  // one exclusion is the completed trail star (`inProgress`), which is only ever
  // a gold-star dot, never a card (world-map.instructions.md, "Priority matrix").
  // The caller (the view) resolves it, since display state — a plain `available`
  // pin vs a completed one — isn't visible to pure ranking. An X-dismissed pin
  // (#7207) is likewise never large — it falls through to the mid/small pass, so
  // the dismissal demotes rather than removes. Both still take their ranked
  // place in the walk below, so the ones that keep a spot keep it there.
  bool mayBeCard(String id) =>
      largeEligibleIds.contains(id) && !dismissedIds.contains(id);

  // Focused pin goes first when it is a candidate this view, so it claims its
  // spot, as a card when it may be one, and the rest yield around it. It is not
  // force-added: a focused pin that isn't a candidate is not walked.
  final ordered = <String>[
    if (focusedId != null && orderedCandidates.contains(focusedId)) focusedId,
    ...orderedCandidates.where((id) => id != focusedId),
  ];

  // Where a pin that is not a card this pass draws instead: a finished pin's
  // star centred on its point (PinTier.isDot), any other pin's mid teardrop
  // above the point.
  Rect lighterPinRectAt(String id, Offset o) => largeEligibleIds.contains(id)
      ? midPinRect(o)
      : Rect.fromCenter(
          center: o,
          width: PinSize.starDotDiameter,
          height: PinSize.starDotDiameter,
        );

  final largeIds = <String>[];
  final placedRects = <Rect>[];
  // The spots kept by the open pin and the higher-ranked live sessions, which
  // no lower-ranked card may cover.
  final keptRects = <Rect>[];
  // The mid spots of the higher-ranked pins left without a card that the mid
  // pass may place. It reaches each of them before any pin below.
  final midSpotsAhead = <Rect>[];

  // Inside the safe area and clear of the controls and the cards placed so far.
  bool isClearSpot(Rect rect) =>
      _fitsWithin(safeArea, rect) &&
      !obstacleRects.any(rect.overlaps) &&
      !placedRects.any(rect.overlaps);

  // The open pin and a live session left without a card keep the spot of the
  // lighter pin they draw as, so the card that takes the slot cannot bury
  // them, but only where that pin will show: on a clear spot, off the spots
  // already kept, with a mid pin to spare and no mid spot ahead that the mid
  // pass may give a higher-ranked pin first. One that would be a dot keeps
  // nothing, and no other pin keeps a spot, so a crowded view still fills its
  // cards: live sessions take the cards first (world-map.instructions.md,
  // "Small, mid and large pins").
  void leaveWithoutCard(String id, Offset o) {
    final midSpot = midPinRect(o);
    final rect = lighterPinRectAt(id, o);
    if ((id == focusedId || liveSessionIds.contains(id)) &&
        midSpotsAhead.length < midBudget &&
        !midSpotsAhead.any(midSpot.overlaps) &&
        isClearSpot(rect) &&
        !keptRects.any(rect.overlaps)) {
      keptRects.add(rect);
    }
    if (isClearSpot(midSpot)) midSpotsAhead.add(midSpot);
  }

  for (final id in ordered) {
    if (largeIds.length >= largeBudget) break;
    final o = screenOffsetOf(id);
    if (o == null) continue;
    if (!mayBeCard(id)) {
      // A closed card keeps a spot only as a live session or the open pin, and
      // at its ranked place: its X lowers its rank for ten minutes, so a card
      // that now outranks it may still draw over it. The open pin is walked
      // first, so it keeps its spot from every card and the learner can tell
      // which activity is open. A finished pin that is not open keeps none, so
      // finished work never takes the next thing's place
      // (world-map.instructions.md, "Closing a card", "Tapping a pin" and
      // "Priority matrix").
      leaveWithoutCard(id, o);
      continue;
    }
    final rect = cardRectAt(o);
    if (!isClearSpot(rect) || keptRects.any(rect.overlaps)) {
      leaveWithoutCard(id, o);
      continue;
    }
    largeIds.add(id);
    placedRects.add(rect);
  }

  return PlacementResult(largeIds: largeIds);
}

/// Whether [inner] sits entirely inside [outer] (all four edges within).
bool _fitsWithin(Rect outer, Rect inner) =>
    inner.left >= outer.left &&
    inner.top >= outer.top &&
    inner.right <= outer.right &&
    inner.bottom <= outer.bottom;

/// The teardrop bounding box for a mid pin whose tip (its geographic point) is
/// at screen [tip]: circular head on top (diameter [headDiameter]), point of
/// height [pointHeight] below, so the box's bottom edge is the tip. Mirrors how
/// the mid marker is anchored — tip at the point, box extending up (see
/// `_markerAlignment` in world_map_view.dart).
Rect midPinRect(
  Offset tip, {
  double headDiameter = PinSize.midDiameter,
  double pointHeight = PinSize.midPointHeight,
}) => Rect.fromLTWH(
  tip.dx - headDiameter / 2,
  tip.dy - (pointHeight + headDiameter),
  headDiameter,
  headDiameter + pointHeight,
);

/// The on-screen rect a pin occupies, given its geographic [tip] in screen
/// coordinates and the tier/state it drew at. The inverse of the marker
/// geometry: every layer anchors its box to the point differently, so anything
/// drawing OVER a pin — the tutorial's spotlight — has to ask here rather than
/// assume a centred box.
///
///  * **mid** (a teardrop, except the inProgress star) hangs its box above the
///    point, tip on it — [midPinRect].
///  * **large** anchors `topCenter`, so the card sits above the point. An
///    activity card's box ([PinSize.mapCardBox]) already holds its tail; a
///    classic card reserves [largeTailHeight] beneath and
///    [largeBadgeOverhang] above and aside.
///  * everything else is a plain box centred on the point.
Rect pinRectAt(
  Offset tip, {
  required PinTier tier,
  required ActivityPinState state,
  required double largeTailHeight,
  required double largeBadgeOverhang,
}) {
  if (tier == PinTier.mid && state != ActivityPinState.inProgress) {
    return midPinRect(tip);
  }
  if (tier == PinTier.large) {
    final box = kMapActivityCards
        ? Size(tier.dotWidth, tier.dotHeight(state))
        : Size(
            tier.dotWidth + largeBadgeOverhang * 2,
            tier.dotHeight(state) + largeTailHeight + largeBadgeOverhang,
          );
    return Rect.fromLTWH(
      tip.dx - box.width / 2,
      tip.dy - box.height,
      box.width,
      box.height,
    );
  }
  final box = tier.markerBox(state);
  return Rect.fromCenter(center: tip, width: box.width, height: box.height);
}

/// The outcome of the mid-pin placement pass ([placeMidPins]): which candidates
/// render as `mid`. A candidate absent from [midIds] was demoted to a small dot
/// — its footprint ran off the safe area, sat under a placed large card (large
/// draws above) or a control drawn over the map, or overlapped a higher-scored
/// mid pin already placed this pass (world-map.instructions.md, pipeline step
/// 4).
class MidPlacementResult {
  final Set<String> midIds;
  const MidPlacementResult({this.midIds = const {}});
}

/// Lay the score-ordered mid candidates onto real screen positions, mirroring
/// [placeLargeCards]: a candidate earns `mid` only if its teardrop footprint
/// ([midPinRect]) fits the unclaimed [safeArea] (on-screen, not under a panel)
/// and overlaps neither an [obstacleRects] footprint (the placed large cards,
/// the course context bar and the controls drawn over the map) nor a mid pin
/// already placed this pass. One that can't is demoted to a small dot (it
/// falls through to the small tier), so a mid pin never stacks on another,
/// hides under a card or a control, or runs off the screen.
///
/// [focusedId] is placed **first** when it is a candidate, so an open pin keeps
/// its mid spot and lower-scored neighbours yield around it (priority Focused →
/// by score, like the large pass). The count is emergent — `min(midBudget, what
/// fits)`; a demoted candidate frees the walk to keep trying lower-scored ones
/// that do fit. [screenOffsetOf] projects an id to its pin tip (null off the
/// projection); injecting it keeps this geometry unit-testable without a live
/// camera.
MidPlacementResult placeMidPins({
  required List<String> orderedCandidates,
  required String? focusedId,
  required Offset? Function(String id) screenOffsetOf,
  required Rect safeArea,
  int midBudget = 10,
  List<Rect> obstacleRects = const [],
  double headDiameter = PinSize.midDiameter,
  double pointHeight = PinSize.midPointHeight,
}) {
  // Focused pin first when it is a candidate, so an open pin claims its spot
  // and the rest yield around it (mirrors placeLargeCards).
  final ordered = <String>[
    if (focusedId != null && orderedCandidates.contains(focusedId)) focusedId,
    ...orderedCandidates.where((id) => id != focusedId),
  ];

  final midIds = <String>{};
  final placedRects = <Rect>[];
  for (final id in ordered) {
    if (midIds.length >= midBudget) break;
    final o = screenOffsetOf(id);
    if (o == null) continue;
    final rect = midPinRect(
      o,
      headDiameter: headDiameter,
      pointHeight: pointHeight,
    );
    // Off the safe area, under a placed large card or a control, or over a
    // higher-scored mid pin: demote to a dot (skip — it isn't added to midIds,
    // so it falls to the small tier).
    if (!_fitsWithin(safeArea, rect)) continue;
    if (obstacleRects.any(rect.overlaps)) continue;
    if (placedRects.any(rect.overlaps)) continue;
    midIds.add(id);
    placedRects.add(rect);
  }

  return MidPlacementResult(midIds: midIds);
}
