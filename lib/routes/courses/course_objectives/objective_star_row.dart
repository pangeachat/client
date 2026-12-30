import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section_scroll_arrow.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';

/// Where one Mission stands in the plan, for its star.
enum ObjectiveStarState { complete, current, later }

/// What one Mission's star draws and says.
class ObjectiveStarData {
  /// Its 1-based place in the plan, said in its accessible name only.
  final int index;
  final String statement;

  /// [statement] is still the original and its translation is on its way.
  final bool translating;
  final ObjectiveStarState state;

  /// The Mission's XP over its threshold, for its accessible name (#9559);
  /// null before progress resolves.
  final MissionProgress? xp;

  /// The Mission on show in the course page's Mission card.
  final bool selected;

  /// Where the teacher's due dates put the class, said in the accessible
  /// name; the full course plan labels it.
  final bool classLocation;

  /// A coursemate pinged a session of this Mission that is still open to
  /// join — a bell on the star, since the map shows only the Mission on show
  /// (#9420).
  final bool pinged;

  /// The Mission's city is not open to the learner yet (org quests doc,
  /// "Progression"): drawn faded, named "not yet open".
  final bool closed;

  /// The course's progress is still on its way: the star shimmers.
  final bool loading;

  const ObjectiveStarData({
    required this.index,
    required this.statement,
    required this.state,
    this.translating = false,
    this.xp,
    this.selected = false,
    this.classLocation = false,
    this.closed = false,
    this.pinged = false,
    this.loading = false,
  });
}

/// The course's Missions as one horizontal row of stars, in plan order. The
/// row never wraps: it scrolls, keeping the Mission on show in view.
class ObjectiveStarRow extends StatefulWidget {
  final List<ObjectiveStarData> items;

  /// Tapping a star, with its 1-based index; null draws the stars inert.
  final void Function(int index)? onTap;

  static const double slotWidth = 44.0;
  static const double slotHeight = 44.0;
  static const double _spacing = 0.0;
  const ObjectiveStarRow({required this.items, this.onTap, super.key});

  @override
  State<ObjectiveStarRow> createState() => _ObjectiveStarRowState();
}

class _ObjectiveStarRowState extends State<ObjectiveStarRow> {
  final ScrollController _controller = ScrollController();
  bool _canBack = false;
  bool _canForward = false;
  int? _revealedIndex;

  static const double _step =
      ObjectiveStarRow.slotWidth + ObjectiveStarRow._spacing;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncArrows);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final back = position.pixels > position.minScrollExtent + 0.5;
    final forward = position.pixels < position.maxScrollExtent - 0.5;
    if (back != _canBack || forward != _canForward) {
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    }
  }

  /// Once per pick, bring the picked star into view (a cold open on Mission 9
  /// shouldn't hide it off the end) together with its neighbour on each
  /// side, so the next star to pick is always on screen and picking star
  /// after star walks the row along. There is room past them for the arrow
  /// over either end, which covers whatever is under it (#9602). The first
  /// reveal jumps; a later pick slides.
  void _revealSelected() {
    final selected = widget.items.indexWhere((item) => item.selected);
    if (selected < 0 || selected == _revealedIndex) return;
    final first = _revealedIndex == null;
    _revealedIndex = selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final position = _controller.position;
      final star = selected * _step;
      final left = star - _step - ObjectiveSectionScrollArrow.width;
      final right =
          star +
          _step +
          ObjectiveStarRow.slotWidth +
          ObjectiveSectionScrollArrow.width;
      final viewport = position.viewportDimension;
      double? target;
      if (right - left > viewport) {
        // Too narrow for both neighbours: centre the picked star.
        target = star + ObjectiveStarRow.slotWidth / 2.0 - viewport / 2.0;
      } else if (left < position.pixels) {
        target = left;
      } else if (right > position.pixels + viewport) {
        target = right - viewport;
      }
      if (target != null) {
        final clamped = target
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
        if (first || MediaQuery.disableAnimationsOf(context)) {
          _controller.jumpTo(clamped);
        } else {
          _controller.animateTo(
            clamped,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      }
      _syncArrows();
    });
  }

  void _scrollBy(int stars) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    // Snap to star boundaries so each press moves exactly one star.
    final current = (position.pixels / _step).round();
    final target = ((current + stars) * _step).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    _revealSelected();
    final onTap = widget.onTap;
    // Every star row gets the arrows, open or collapsed: nothing else brings
    // the stars past the edge to a mouse, which can't drag the row.
    // The arrows are the activity row's (ActivityCarousel): each floats over
    // its edge and exists only while the row can still move that way — never a
    // hidden-but-present arrow, whose semantics node would swallow taps meant
    // for the star beneath it on web.
    final stars = Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _syncArrows();
            });
            return false;
          },
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: ObjectiveStarRow._spacing,
              children: [
                for (final item in widget.items)
                  ObjectiveStar(
                    item: item,
                    count: widget.items.length,
                    onTap: onTap == null ? null : () => onTap(item.index),
                  ),
              ],
            ),
          ),
        ),
        if (_canBack)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            child: ObjectiveSectionScrollArrow(
              direction: ArrowDirection.back,
              onTap: () => _scrollBy(-1),
            ),
          ),
        if (_canForward)
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            child: ObjectiveSectionScrollArrow(
              direction: ArrowDirection.forward,
              onTap: () => _scrollBy(1),
            ),
          ),
      ],
    );
    // A star is centred in a slot as wide as the largest star, so a smaller
    // first one would stand in from the edge the row starts at; pull the row
    // back by that inset, so the first star itself starts where the lines
    // under it do.
    final first = widget.items.firstOrNull;
    final inset = first == null
        ? 0.0
        : (ObjectiveStarRow.slotWidth - ObjectiveStar.drawnSize(first)) / 2.0;
    final row = Transform.translate(
      offset: Offset(
        Directionality.of(context) == TextDirection.rtl ? inset : -inset,
        0,
      ),
      child: stars,
    );
    return row;
  }
}
