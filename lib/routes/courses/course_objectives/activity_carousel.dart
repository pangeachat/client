import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/chat_details/activity_suggestion_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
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

  /// The card the Mission card's Play opens (#9559): a small "Up next" label
  /// in Play's colour sits just above it. The label belongs to the card, so
  /// it scrolls away with it rather than naming whichever card slides under
  /// the button, and nothing touches the card itself, so its corner tags and
  /// footer stay as they are. The row grows by the label's line to hold it.
  /// Null everywhere else.
  final String? highlightedActivityId;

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

  const ActivityCarousel({
    super.key,
    required this.activities,
    required this.onTap,
    required this.xpByActivity,
    required this.liveStateByActivity,
    required this.availableParticipants,
    this.timesCompletedByActivity,
    this.pingedActivityId,
    this.highlightedActivityId,
    this.spacing = 16.0,
    this.cardWidth,
    this.cardHeight,
    this.interactive = true,
    required this.courseId,
    this.discussionsInAnyCourse = false,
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
      widget.cardHeight ?? (_isColumnMode ? 280.0 : 225.0);

  double get _cardScrollDistance => _cardWidth + widget.spacing;

  /// The line above the cards the "Up next" label sits on.
  static const double _labelHeight = 16.0;

  double get _labelSpace =>
      widget.highlightedActivityId == null ? 0.0 : _labelHeight;

  /// Where the cards start in the row: under its top padding and the
  /// "Up next" line.
  double get _cardsTop => widget.spacing / 2.0 + _labelSpace;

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
          height: _cardHeight + _labelSpace,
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
                  ids: [for (final a in widget.activities) a.activityId],
                  child: ListView.separated(
                    controller: _scrollController,
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.activities.length,
                    separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
                    padding: EdgeInsets.only(
                      top: _cardsTop,
                      bottom: widget.spacing / 2.0,
                    ),
                    itemBuilder: (context, index) {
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
                      final highlighted =
                          ref.activityId == widget.highlightedActivityId;
                      // A discussion is never dimmed, stamped or pinged.
                      final framed = switch (ref.plan.activityMode.cardStyle) {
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
                      final card = !highlighted
                          ? framed
                          : Stack(
                              clipBehavior: Clip.none,
                              children: [
                                framed,
                                Positioned(
                                  top: -_labelHeight - 2.0,
                                  left: 2.0,
                                  child: IgnorePointer(
                                    child: _UpNextLabel(height: _labelHeight),
                                  ),
                                ),
                              ],
                            );
                      // The course preview's cards open nothing (#7826), so they are
                      // neither tap targets nor Tab stops.
                      if (!widget.interactive) return card;
                      // One node carrying the card's text, a button role, focus and
                      // tap, with the gold keyboard ring along the card's own edge.
                      return Semantics(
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
                            borderRadius: BorderRadius.all(
                              Radius.circular(12.0),
                            ),
                          ),
                          child: card,
                        ),
                      );
                    },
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
              // The scroll arrows overlay the ends of the ListView. Only mount
              // the arrow that is currently usable — a hidden-but-present arrow
              // (IgnorePointer / opacity 0) still leaves a semantics node at the
              // edge that, on Flutter web, lets a tap fall through to the card
              // beneath it.
              // Over the cards only, not the "Up next" line above them: the
              // strips are filled, and from the top they painted over the foot
              // of Play's glow (#9559).
              Positioned(
                left: 0,
                top: _cardsTop,
                bottom: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _showBackArrowNotifier,
                  builder: (context, showArrow, _) => showArrow
                      ? ObjectiveSectionScrollArrow(
                          direction: ArrowDirection.back,
                          onTap: () => _scrollByArrow(ArrowDirection.back),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              Positioned(
                right: 0,
                top: _cardsTop,
                bottom: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _showForwardArrowNotifier,
                  builder: (context, showArrow, _) => showArrow
                      ? ObjectiveSectionScrollArrow(
                          direction: ArrowDirection.forward,
                          onTap: () => _scrollByArrow(ArrowDirection.forward),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The small "Up next" over the card the Mission card's Play opens.
class _UpNextLabel extends StatelessWidget {
  final double height;

  const _UpNextLabel({required this.height});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.primary;
    return SizedBox(
      height: height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2.0,
        children: [
          Icon(Icons.arrow_downward_rounded, size: 12.0, color: ink),
          Text(
            L10n.of(context).upNext,
            style: theme.textTheme.labelSmall?.copyWith(
              color: ink,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
