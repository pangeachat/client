import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Part of a word card blurred because it would give a practice answer away
/// (Will, 2026-12-12): the meaning of the word being practised stays blurred,
/// and its emojis are blurred behind an eye button that reveals them, a
/// clue the learner may choose to take.
///
/// While hidden, the part takes no taps and says nothing to a screen reader,
/// since its text is the answer.
class ConcealedAnswer extends StatefulWidget {
  final Widget child;

  /// The eye button's accessible name. Null for a part that stays hidden.
  final String? revealLabel;

  const ConcealedAnswer({required this.child, this.revealLabel, super.key});

  @override
  State<ConcealedAnswer> createState() => _ConcealedAnswerState();
}

class _ConcealedAnswerState extends State<ConcealedAnswer> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    if (_revealed) return widget.child;
    final revealLabel = widget.revealLabel;
    return Stack(
      alignment: Alignment.center,
      children: [
        ExcludeSemantics(
          child: IgnorePointer(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
              child: widget.child,
            ),
          ),
        ),
        if (revealLabel != null)
          IconButton.filledTonal(
            tooltip: revealLabel,
            icon: const Icon(Icons.visibility_outlined),
            onPressed: () => setState(() => _revealed = true),
          ),
      ],
    );
  }
}
