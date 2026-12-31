import 'package:flutter/material.dart';

/// The scrolling page a practice exercise sits on. The page outlives the
/// exercise, so each new one starts it at the top: a learner who scrolled to
/// the last choices would otherwise not see the next word.
class PracticeExerciseScroll extends StatefulWidget {
  /// The exercise on screen, or null while one loads.
  final Object? exercise;
  final Widget child;

  const PracticeExerciseScroll({
    required this.exercise,
    required this.child,
    super.key,
  });

  @override
  State<PracticeExerciseScroll> createState() => _PracticeExerciseScrollState();
}

class _PracticeExerciseScrollState extends State<PracticeExerciseScroll> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(PracticeExerciseScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.exercise, widget.exercise)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0.0);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(controller: _scroll, child: widget.child);
}
