import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/chat_details/activity_suggestion_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section_scroll_arrow.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A horizontal row of activity cards, in the order it is given them. Shared by
/// the Missions of the full course plan ([ObjectiveSection], which orders by
/// party size) and the course page's Activities row (ordered by the
/// Priority matrix), so both draw the same card, dimming, completion overlay
/// and ping bell.
class ActivityCarousel extends StatefulWidget {
  /// The activities to draw, already in display order — this widget never
  /// reorders them.
  final List<QuestActivity> activities;

  final void Function(QuestActivity) onTap;

  /// The learner's total XP from an activity's sessions in their current
  /// language once they have finished it, zero before then (#9559). Above
  /// zero is what "finished" means: the card wears the completed stamp with
  /// this number.
  final int Function(String) xpByActivity;

  /// How many times the learner has finished an activity, for the ×N on its
  /// completed stamp. Null counts a completed activity once.
  final int Function(String activityId)? timesCompletedByActivity;

  /// The activity's live map-pin state (frame + pill) and its open
  /// sessions, resolved by the parent which holds the course room.
  final ({
    ActivityPinState? state,
    int openSessions,
    List<String> participants,
    int openSlots,
  })
  Function(String activityId)
  liveStateByActivity;

  /// Course members available to fill activity roles (start-page invite math),
  /// or null until it loads. An activity needing more than this — and not
  /// already live — renders dimmed.
  final int? availableParticipants;

  /// The activity a course ping pointed at, when it is drawn in this row — its
  /// card gets the bell badge (#8319). Null everywhere else.
  final String? pingedActivityId;

  final double spacing;
  final double? cardWidth;
  final double? cardHeight;

  /// Whether the cards act as tap targets. False in the course PREVIEW
  /// (#7826), where [onTap] is a no-op — the cursor shouldn't advertise a
  /// click that does nothing.
  final bool interactive;

  /// The course the row lists, for its discussion cards ([DiscussionCard.courseId]).
  final String? courseId;

  /// The learner's history across courses ([DiscussionCard.anyCourse]).
  final bool discussionsInAnyCourse;

  /// Opens practice from a card at the start of the row, in the activity
  /// cards' own shape. Null draws no such card.
  final VoidCallback? onPractice;

  /// How many words practice drills, for the practice card's accessible
  /// name; null leaves the count out.
  final int? practiceWordCount;

  /// The one card that pulses as the suggested next step: the practice card,
  /// or the activity with [glowActivityId]. Neither set leaves the row still.
  final bool glowPractice;
  final String? glowActivityId;

  /// The margin on each side of the row, which scrolling cards and the
  /// arrows run out into: the inset of whatever holds the row, so the cards
  /// scroll to its edge while the first rests at that inset.
  final double edgeBleed;

  static const double defaultEdgeBleed = 16.0;

  /// The practice card's id among the row's keyboard stops.
  static const String practiceCardId = 'practice-card';

  static const double defaultSpacing = 16.0;
  static const BorderRadius cardRadius = BorderRadius.all(
    Radius.circular(12.0),
  );

  const ActivityCarousel({
    super.key,
    required this.activities,
    required this.onTap,
    required this.xpByActivity,
    required this.liveStateByActivity,
    required this.availableParticipants,
    this.timesCompletedByActivity,
    this.pingedActivityId,
    this.spacing = defaultSpacing,
    this.cardWidth,
    this.cardHeight,
    this.interactive = true,
    required this.courseId,
    this.discussionsInAnyCourse = false,
    this.onPractice,
    this.practiceWordCount,
    this.glowPractice = false,
    this.glowActivityId,
    this.edgeBleed = defaultEdgeBleed,
  });

  /// Whether the learner can start an activity now — what a card dims on
  /// and the course page's queue ranks on (#9559), so a card ranks where it
  /// looks. A course that can fill its [roles] (the bot is a seat), a live
  /// session already filled, or a finished activity (its replay is never
  /// dimmed). Unknown headcount counts as startable.
  static bool canStart({
    required int? availableParticipants,
    required bool complete,
    required bool live,
    required int roles,
  }) =>
      availableParticipants == null ||
      complete ||
      live ||
      roles <= availableParticipants;

  /// A card's default width here: wider in column mode.
  static double defaultCardWidth(BuildContext context) =>
      FluffyThemes.isColumnMode(context) ? 160.0 : 120.0;

  /// The row's default height here: taller in column mode.
  static double defaultCardHeight(BuildContext context) =>
      FluffyThemes.isColumnMode(context) ? 280.0 : 225.0;

  /// Which card of a Can-Do's row pulses as the suggested next step, so one
  /// card always asks to be pressed: the row's lead activity while it is
  /// still to do or under way; Practice once the lead has been played, or
  /// when there is no activity. Nothing pulses where nothing can be pressed
  /// ([interactive] false), or where the only choice would be a Practice the
  /// row does not offer.
  static ActivityRowSuggestion suggestedStep({
    required bool interactive,
    required bool canPractice,
    required String? leadActivityId,
    required bool leadPlayed,
  }) {
    if (!interactive) return const ActivityRowSuggestion.none();
    if (leadActivityId != null && !leadPlayed) {
      return ActivityRowSuggestion.activity(leadActivityId);
    }
    if (canPractice) return const ActivityRowSuggestion.practice();
    return leadActivityId == null
        ? const ActivityRowSuggestion.none()
        : ActivityRowSuggestion.activity(leadActivityId);
  }

  @override
  State<ActivityCarousel> createState() => _ActivityCarouselState();
}

class _ActivityCarouselState extends State<ActivityCarousel> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showBackArrowNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _showForwardArrowNotifier = ValueNotifier(false);

  bool get _isColumnMode => FluffyThemes.isColumnMode(context);
  double get _cardWidth =>
      widget.cardWidth ?? ActivityCarousel.defaultCardWidth(context);
  double get _cardHeight =>
      widget.cardHeight ?? ActivityCarousel.defaultCardHeight(context);

  double get _cardScrollDistance => _cardWidth + widget.spacing;

  /// Where the cards start in the row: under its top padding.
  double get _cardsTop => widget.spacing / 2.0;

  bool get _showBackArrow {
    try {
      return _scrollController.hasClients && _scrollController.offset > 0;
    } catch (_) {
      // silent-ok: not laid out yet, so there is no arrow to show.
    }
    return false;
  }

  bool get _showForwardArrow {
    try {
      if (_scrollController.hasClients) {
        final position = _scrollController.position;
        if (position.hasContentDimensions) {
          return position.pixels < position.maxScrollExtent;
        }
      }
    } catch (_) {
      // silent-ok: not laid out yet, so there is no arrow to show.
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateArrowVisibility);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateArrowVisibility);
    _scrollController.dispose();
    _showBackArrowNotifier.dispose();
    _showForwardArrowNotifier.dispose();
    super.dispose();
  }

  void _updateArrowVisibility() {
    _showBackArrowNotifier.value = _showBackArrow;
    _showForwardArrowNotifier.value = _showForwardArrow;
  }

  void _scrollByArrow(ArrowDirection direction) {
    if (!_scrollController.hasClients) return;

    final offset = _scrollController.offset;
    final maxExtent = _scrollController.position.maxScrollExtent;

    final delta = direction == ArrowDirection.forward
        ? _cardScrollDistance
        : -_cardScrollDistance;

    final targetOffset = (offset + delta).clamp(0.0, maxExtent);

    _scrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  /// 1 when the practice card leads the row.
  int get _lead => widget.onPractice == null ? 0 : 1;

  bool get _listsDiscussions => widget.activities.any(
    (a) => a.plan.activityMode.cardStyle == ActivityCardStyle.discussion,
  );

  /// Where the learner stands in each of the row's discussions, read in one
  /// pass over their rooms for the whole row.
  Map<String, DiscussionStanding> _discussionStandings(Client client) =>
      widget.discussionsInAnyCourse
      ? client.discussionStandingsInAnyCourse()
      : client.discussionStandingsIn(widget.courseId);

  @override
  Widget build(BuildContext context) {
    // Only a row with a discussion reads the rooms and follows sync: a
    // discussion card's pills and unread bubble follow the learner's room.
    final client = _listsDiscussions ? Matrix.of(context).client : null;
    return StreamBuilder(
      stream: client?.onSync.stream,
      builder: (context, _) {
        final discussionStandings = client == null
            ? const <String, DiscussionStanding>{}
            : _discussionStandings(client);
        return SizedBox(
          height: _cardHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              NotificationListener<ScrollMetricsNotification>(
                onNotification: (ScrollMetricsNotification notification) {
                  _updateArrowVisibility();
                  return true;
                },
                // One Tab stop for the row, with the arrow keys moving between its
                // cards and scrolling them into view
                // (accessibility.instructions.md, "One Tab stop per list").
                child: RovingFocusGroup(
                  ids: [
                    if (widget.onPractice != null)
                      ActivityCarousel.practiceCardId,
                    for (final a in widget.activities) a.activityId,
                  ],
                  // The cards run out to the panel's edge (the row's own
                  // margin), where the arrows sit, and the pulsing card's
                  // glow has room above and below.
                  child: ClipRect(
                    clipper: _BleedClipper(widget.edgeBleed),
                    child: ListView.separated(
                      controller: _scrollController,
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      itemCount: widget.activities.length + _lead,
                      separatorBuilder: (_, _) =>
                          SizedBox(width: widget.spacing),
                      padding: EdgeInsets.only(
                        top: _cardsTop,
                        bottom: widget.spacing / 2.0,
                      ),
                      itemBuilder: (context, listIndex) {
                        if (listIndex < _lead) {
                          return _PracticeCard(
                            onTap: widget.onPractice!,
                            wordCount: widget.practiceWordCount,
                            glow: widget.glowPractice,
                            width: _cardWidth,
                          );
                        }
                        final index = listIndex - _lead;
                        final ref = widget.activities[index];
                        final xpEarned = widget.xpByActivity(ref.activityId);
                        final complete = xpEarned > 0;
                        final liveState = widget.liveStateByActivity(
                          ref.activityId,
                        );
                        // A completed activity keeps its live state: the card
                        // frames it and stamps the completion beside it.
                        final pinState = liveState.state;
                        final timesCompleted = complete
                            ? (widget.timesCompletedByActivity?.call(
                                        ref.activityId,
                                      ) ??
                                      1)
                                  .clamp(1, 99)
                            : 0;
                        // Dim activities that can't be started yet: the course lacks
                        // enough members for their roles (tapping opens the start page's
                        // Invite CTA). A live (ongoing/joinable) session already filled
                        // its seats so it never dims
                        final canStart = ActivityCarousel.canStart(
                          availableParticipants: widget.availableParticipants,
                          complete: complete,
                          live: liveState.state != null,
                          roles: ref.plan.req.numberOfParticipants,
                        );
                        // A discussion is never dimmed, stamped or pinged.
                        final card = switch (ref.plan.activityMode.cardStyle) {
                          ActivityCardStyle.discussion => DiscussionCard(
                            plan: ref.plan,
                            translating: ref.translating,
                            standing:
                                discussionStandings[ref.activityId] ??
                                const DiscussionStanding(),
                            width: _cardWidth,
                            height: _cardHeight,
                            fontSize: _isColumnMode ? 16.0 : 12.0,
                            fontSizeSmall: _isColumnMode ? 12.0 : 8.0,
                            iconSize: _isColumnMode ? 12.0 : 8.0,
                            xpEarned: xpEarned,
                          ),
                          ActivityCardStyle.activity => Stack(
                            // The card's state banner peeks past its top-left
                            // corner, so this wrapping Stack must not clip it.
                            clipBehavior: Clip.hardEdge,
                            children: [
                              Opacity(
                                opacity: canStart ? 1.0 : 0.5,
                                child: ActivitySuggestionCard(
                                  activity: ref.plan,
                                  translating: ref.translating,
                                  width: _cardWidth,
                                  height: _cardHeight,
                                  fontSize: _isColumnMode ? 16.0 : 12.0,
                                  fontSizeSmall: _isColumnMode ? 12.0 : 8.0,
                                  iconSize: _isColumnMode ? 12.0 : 8.0,
                                  pinState: pinState,
                                  openSessions: liveState.openSessions,
                                  participants: liveState.participants,
                                  openSlots: liveState.openSlots,
                                  timesCompleted: timesCompleted,
                                  xpEarned: xpEarned,
                                  // The course-ping bell rides in the live state's
                                  // tab (#9559).
                                  pinged:
                                      pinState != null &&
                                      ref.activityId == widget.pingedActivityId,
                                ),
                              ),
                              // A ping on a card with no live state to carry it
                              // (#8319): the bell alone, top-left.
                              if (pinState == null &&
                                  ref.activityId == widget.pingedActivityId)
                                Positioned(
                                  top: 8.0,
                                  left: 6.0,
                                  child: CoursePingBadge(pinState: pinState),
                                ),
                            ],
                          ),
                        };
                        // The course preview's cards open nothing (#7826), so they are
                        // neither tap targets nor Tab stops.
                        if (!widget.interactive) return card;
                        // One node carrying the card's text, a button role, focus and
                        // tap, with the gold keyboard ring along the card's own edge.
                        final target = Semantics(
                          button: true,
                          child: FocusRingTapTarget(
                            // In a preview (no room), open the activity as a standalone
                            // world object (`/<activityId>`). In a joined course, open it
                            // as the focused detail over the map: DROP the `left=course`
                            // card (so it isn't left blank beside the activity) but KEEP
                            // the `?m=course:` filter. That surviving course scope is what
                            // marks this plan as the card's child: its close is a back-arrow
                            // that reopens the card (a pin-opened plan drops the scope and so
                            // closes with an X). The map stays course-scoped and zooms to
                            // this activity (`mapFocusFor` → `ActivityFocus`). See
                            // routing.instructions.md.
                            onTap: () => widget.onTap(ref),
                            focusNode: RovingFocusGroup.nodeOf(
                              context,
                              ref.activityId,
                            ),
                            shape: const RoundedRectangleBorder(
                              borderRadius: ActivityCarousel.cardRadius,
                            ),
                            child: card,
                          ),
                        );
                        return PulsingGlow(
                          enabled: ref.activityId == widget.glowActivityId,
                          continuous: true,
                          borderRadius: ActivityCarousel.cardRadius,
                          child: _PressableCard(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest,
                            child: target,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              // No BlockSemantics here (#8011): blocking is tree-order, not
              // geometric, so it would drop every card's semantics node in the
              // row — and on Flutter web with the semantics tree on (staging
              // forces it via ENABLE_SEMANTICS) a node-less card cannot be
              // clicked at all. Worse, the section's labeled container then
              // merges with the only surviving node (the arrow) into one
              // row-sized button, so every card click scrolls. Each arrow
              // instead defends its own strip with an opaque semantics hit
              // test — see ObjectiveSectionScrollArrow.
              // The scroll arrows float over the ends of the row. Only the
              // arrow that is currently usable is mounted: a hidden-but-present
              // arrow still leaves a semantics node at the edge that, on
              // Flutter web, lets a tap fall through to the card beneath it.
              Positioned(
                left: 0,
                top: _cardsTop,
                bottom: 0,
                child: _FadingScrollArrow(
                  visible: _showBackArrowNotifier,
                  direction: ArrowDirection.back,
                  onTap: () => _scrollByArrow(ArrowDirection.back),
                ),
              ),
              Positioned(
                right: 0,
                top: _cardsTop,
                bottom: 0,
                child: _FadingScrollArrow(
                  visible: _showForwardArrowNotifier,
                  direction: ArrowDirection.forward,
                  onTap: () => _scrollByArrow(ArrowDirection.forward),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Which card of the row pulses: Practice, the activity with [activityId], or
/// neither.
class ActivityRowSuggestion {
  final bool practice;
  final String? activityId;

  const ActivityRowSuggestion.none() : practice = false, activityId = null;
  const ActivityRowSuggestion.practice() : practice = true, activityId = null;
  const ActivityRowSuggestion.activity(String this.activityId)
    : practice = false;
}

/// Practice as the row's first card, the size and corner of an activity card,
/// with a large icon over its name.
class _PracticeCard extends StatelessWidget {
  final VoidCallback onTap;
  final int? wordCount;
  final bool glow;
  final double width;

  const _PracticeCard({
    required this.onTap,
    required this.wordCount,
    required this.glow,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wordCount = this.wordCount;
    return PulsingGlow(
      enabled: glow,
      continuous: true,
      borderRadius: ActivityCarousel.cardRadius,
      child: _PressableCard(
        color: scheme.secondaryContainer,
        child: Semantics(
          button: true,
          // Says how many words it drills.
          label: wordCount == null
              ? l10n.practice
              : '${l10n.practice}, ${l10n.wordCount(wordCount)}',
          child: FocusRingTapTarget(
            onTap: onTap,
            focusNode: RovingFocusGroup.nodeOf(
              context,
              ActivityCarousel.practiceCardId,
            ),
            shape: const RoundedRectangleBorder(
              borderRadius: ActivityCarousel.cardRadius,
            ),
            child: ExcludeSemantics(
              child: Container(
                width: width,
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: ActivityCarousel.cardRadius,
                ),
                padding: const EdgeInsets.all(8.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 12.0,
                  children: [
                    Icon(
                      MissionRingPalette.practiceIcon,
                      size: FluffyThemes.isColumnMode(context) ? 72.0 : 56.0,
                      color: scheme.onSecondaryContainer,
                    ),
                    Text(
                      l10n.practice,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSecondaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the row's round scroll arrows, fading in while there is more of the
/// row its way and out at that end. A fading-out arrow takes no taps, so it
/// never covers the card under it.
class _FadingScrollArrow extends StatelessWidget {
  final ValueNotifier<bool> visible;
  final ArrowDirection direction;
  final VoidCallback onTap;

  const _FadingScrollArrow({
    required this.visible,
    required this.direction,
    required this.onTap,
  });

  static const Duration _fade = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: visible,
    builder: (context, showArrow, _) => AnimatedSwitcher(
      duration: _fade,
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        builder: (context, faded) => IgnorePointer(
          ignoring: animation.status == AnimationStatus.reverse,
          child: faded,
        ),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: showArrow
          ? Center(
              key: const ValueKey('arrow'),
              child: ObjectiveSectionScrollArrow(
                floating: true,
                direction: direction,
                onTap: onTap,
              ),
            )
          : const SizedBox.shrink(key: ValueKey('none')),
    ),
  );
}

/// The pressable look of the app's raised buttons on a card of the row: a
/// darker lip under it that the card sinks onto while pressed, and a light
/// wash over the card while a pointer is over it. It only draws; the tap,
/// focus and semantics stay the child's. A card that opens nothing is drawn
/// without it.
class _PressableCard extends StatefulWidget {
  /// The card's own fill; the lip is a darker shade of it.
  final Color color;
  final Widget child;

  const _PressableCard({required this.color, required this.child});

  static const double lip = 5.0;

  /// Material's hover state layer: 8% of the content colour.
  static const double _hoverOpacity = 0.08;
  static const Duration _hoverFade = Duration(milliseconds: 120);

  @override
  State<_PressableCard> createState() => _PressableCardState();
}

class _PressableCardState extends State<_PressableCard> {
  bool _down = false;
  bool _hovered = false;

  void _set(bool down) {
    if (_down != down && mounted) setState(() => _down = down);
  }

  void _setHovered(bool hovered) {
    if (_hovered != hovered && mounted) setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final lipColor = Color.alphaBlend(
      Colors.black.withAlpha(110),
      widget.color,
    );
    final wash = Theme.of(context).colorScheme.onSurface.withValues(
      alpha: _hovered ? _PressableCard._hoverOpacity : 0.0,
    );
    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: Stack(
          children: [
            Positioned.fill(
              top: _PressableCard.lip,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: lipColor,
                  borderRadius: ActivityCarousel.cardRadius,
                ),
              ),
            ),
            AnimatedPadding(
              duration: const Duration(milliseconds: 100),
              padding: EdgeInsets.only(
                top: _down ? _PressableCard.lip : 0.0,
                bottom: _down ? 0.0 : _PressableCard.lip,
              ),
              // Drawn over the card and never hit: the card under it keeps
              // the pointer.
              child: AnimatedContainer(
                duration: _PressableCard._hoverFade,
                foregroundDecoration: BoxDecoration(
                  color: wash,
                  borderRadius: ActivityCarousel.cardRadius,
                ),
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Clips a row to its own box grown by [bleed] on every side.
class _BleedClipper extends CustomClipper<Rect> {
  final double bleed;

  const _BleedClipper(this.bleed);

  @override
  Rect getClip(Size size) => (Offset.zero & size).inflate(bleed);

  @override
  bool shouldReclip(_BleedClipper oldClipper) => oldClipper.bleed != bleed;
}
