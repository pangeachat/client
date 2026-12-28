import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section_scroll_arrow.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';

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

  /// Draw the Mission on show's statement on one line under the row — for the
  /// collapsed course header and peek, where no Mission card below names it.
  final bool collapsed;

  static const double slotWidth = 38.0;
  static const double slotHeight = 40.0;
  static const double _spacing = 2.0;
  static const double _statementGap = 4.0;
  static const double _statementHeight = 22.0;

  /// The row's height when [collapsed], at the default text size.
  static const double collapsedHeight =
      slotHeight + _statementGap + _statementHeight;

  /// How much taller the statement's line is at the device's text size. Every
  /// surface that states the collapsed header's height adds it, so they still
  /// meet without a jump (#8866).
  static double textGrowth(BuildContext context) {
    final fontSize = _statementStyle(context)?.fontSize ?? 14.0;
    final factor = MediaQuery.textScalerOf(context).factorAt(fontSize);
    return math.max(0.0, _statementHeight * (factor - 1.0));
  }

  /// [collapsedHeight] at the device's text size.
  static double collapsedHeightOf(BuildContext context) =>
      collapsedHeight + textGrowth(context);

  static TextStyle? _statementStyle(BuildContext context) => Theme.of(
    context,
  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.2);

  const ObjectiveStarRow({
    required this.items,
    this.onTap,
    this.collapsed = false,
    super.key,
  });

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
  /// shouldn't hide it off the end), with room past it for the arrow over
  /// either end, which covers whatever is under it (#9602), and for a glimpse
  /// of the next star where there is no arrow.
  void _revealSelected() {
    final selected = widget.items.indexWhere((item) => item.selected);
    if (selected < 0 || selected == _revealedIndex) return;
    _revealedIndex = selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final position = _controller.position;
      final star = selected * _step;
      final left = star - ObjectiveSectionScrollArrow.width;
      final right =
          star + ObjectiveStarRow.slotWidth + ObjectiveSectionScrollArrow.width;
      final viewport = position.viewportDimension;
      double? target;
      if (left < position.pixels) {
        target = left;
      } else if (right > position.pixels + viewport) {
        target = right - viewport;
      }
      if (target != null) {
        _controller.jumpTo(
          target.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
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
    // With a Mission on show in the open page, the Mission card's own arrows
    // step along the plan and the row follows. Collapsed, or with none on show
    // (a complete course), nothing else would bring the stars past the edge to
    // a mouse, which can't drag the row.
    final showArrows =
        widget.collapsed || !widget.items.any((item) => item.selected);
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
        if (showArrows && _canBack)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            child: ObjectiveSectionScrollArrow(
              direction: ArrowDirection.back,
              onTap: () => _scrollBy(-1),
            ),
          ),
        if (showArrows && _canForward)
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
    if (!widget.collapsed) return row;
    final shown = widget.items.firstWhereOrNull((item) => item.selected);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row,
        const SizedBox(height: ObjectiveStarRow._statementGap),
        SizedBox(
          height:
              ObjectiveStarRow._statementHeight +
              ObjectiveStarRow.textGrowth(context),
          // The star's accessible name already says it.
          child: shown == null
              ? null
              : ExcludeSemantics(
                  child: TranslatingTitle(
                    shown.statement,
                    translating: shown.translating,
                    maxLines: 1,
                    style: ObjectiveStarRow._statementStyle(context),
                  ),
                ),
        ),
      ],
    );
  }
}
