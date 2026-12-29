import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_button.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';

/// A section heading that the open course page shows and the low panel does
/// not, grown in and out as one replaces the other.
///
/// The page and the low panel are two widgets swapped at a panel height, so
/// the heading would appear and vanish in one frame and the stars under it
/// would jump by its height. Each side wraps the heading in one of these: the
/// side arriving right after the other animates from where the other left
/// it, and a side that arrives by itself (the page opened at full height, the
/// course opened low) starts where it rests.
class CourseSectionHeaderHandoff extends StatefulWidget {
  /// Whether the heading rests shown here (the open page) or gone (the low
  /// panel).
  final bool shown;
  final Widget child;

  const CourseSectionHeaderHandoff({
    required this.shown,
    required this.child,
    super.key,
  });

  static const Duration duration = Duration(milliseconds: 220);

  /// How recently the other side must have been on screen for this one to
  /// count as replacing it.
  static const Duration _handoffWindow = Duration(milliseconds: 400);

  static ({bool shown, DateTime at})? _last;

  @visibleForTesting
  static void reset() => _last = null;

  @override
  State<CourseSectionHeaderHandoff> createState() =>
      _CourseSectionHeaderHandoffState();
}

class _CourseSectionHeaderHandoffState extends State<CourseSectionHeaderHandoff>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    final target = widget.shown ? 1.0 : 0.0;
    final last = CourseSectionHeaderHandoff._last;
    final replacesOther =
        last != null &&
        last.shown != widget.shown &&
        DateTime.now().difference(last.at) <
            CourseSectionHeaderHandoff._handoffWindow;
    _controller = AnimationController(
      vsync: this,
      duration: CourseSectionHeaderHandoff.duration,
      value: replacesOther ? 1.0 - target : target,
    );
    if (replacesOther) {
      _controller.animateTo(target, curve: Curves.easeOutCubic);
    }
    _mark();
  }

  void _mark() => CourseSectionHeaderHandoff._last = (
    shown: widget.shown,
    at: DateTime.now(),
  );

  @override
  void dispose() {
    // The other side takes over from the moment this one leaves.
    if (CourseSectionHeaderHandoff._last?.shown == widget.shown) _mark();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) {
      final value = _controller.value;
      if (value == 0.0) return const SizedBox.shrink();
      if (value == 1.0) return child!;
      // On its way: not for a pointer or a screen reader until it rests.
      return IgnorePointer(
        child: ExcludeSemantics(
          child: ClipRect(
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              heightFactor: value,
              child: Opacity(opacity: value, child: child),
            ),
          ),
        ),
      );
    },
  );
}

/// The Itinerary section's heading, one widget for the open page and for the
/// low panel's copy of it that shrinks away.
class CourseItineraryHeader extends StatelessWidget {
  /// Opens the full course plan. Null in the low panel, whose copy is on its
  /// way out and is not worked.
  final VoidCallback? onExpand;

  const CourseItineraryHeader({required this.onExpand, super.key});

  /// The space between the heading and the stars.
  static const double gap = 4.0;

  @override
  Widget build(BuildContext context) {
    final title = L10n.of(context).courseItinerary;
    return CourseSectionHeader(
      title: title,
      icon: Icons.map_outlined,
      actions: [
        CourseSectionButton(section: title, onPressed: onExpand ?? () {}),
      ],
    );
  }
}
