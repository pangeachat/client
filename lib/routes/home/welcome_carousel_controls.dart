import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';

/// The row under the welcome carousel, with the gaps above and below it: one
/// dot per slide, each a button that shows its slide, and a button that
/// pauses or resumes the slides (signup-and-login.instructions.md, #10334).
class WelcomeCarouselControls extends StatelessWidget {
  static const double _dotSize = 8.0;
  static const double _gap = 24.0;

  /// The height the row takes, gaps included. The buttons' targets reach into
  /// the gaps, so making the dots buttons moved nothing.
  static const double height = _gap + _dotSize + _gap;

  /// The side of a dot's square target, the least a pointer target may be
  /// (WCAG 2.5.8).
  static const double _dotTarget = 24.0;
  static const double _playTarget = 40.0;

  final int count;
  final int current;
  final ValueChanged<int> onSelect;

  /// Whether the slides are advancing on their own. Null leaves the
  /// pause button out, for when they never do.
  final bool? playing;

  /// Called with the state the button offered when it was pressed, so two
  /// presses in one frame cannot undo each other.
  final ValueChanged<bool> onPlayingChanged;

  const WelcomeCarouselControls({
    required this.count,
    required this.current,
    required this.onSelect,
    required this.playing,
    required this.onPlayingChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final playing = this.playing;
    final playLabel = playing == true
        ? l10n.welcomePauseSlides
        : l10n.welcomePlaySlides;
    final ids = List.generate(count, (index) => '$index');

    return SizedBox(
      height: height,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Balances the pause button, so the dots stay centred.
          if (playing != null) const SizedBox(width: _playTarget),
          RovingFocusGroup(
            ids: ids,
            selectedId: '$current',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < count; index++)
                  _SlideDot(
                    rovingId: ids[index],
                    label: l10n.welcomeSlideOfCount(index + 1, count),
                    selected: index == current,
                    onTap: () => onSelect(index),
                  ),
              ],
            ),
          ),
          if (playing != null)
            Tooltip(
              message: playLabel,
              excludeFromSemantics: true,
              child: FocusRingTapTarget(
                label: playLabel,
                shape: const CircleBorder(),
                twoToneRing: true,
                onTap: () => onPlayingChanged(!playing),
                child: SizedBox.square(
                  dimension: _playTarget,
                  child: Icon(
                    playing ? Icons.pause : Icons.play_arrow,
                    size: 20.0,
                    color: colorScheme.primary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SlideDot extends StatelessWidget {
  final String rovingId;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SlideDot({
    required this.rovingId,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return FocusRingTapTarget(
      label: label,
      selected: selected,
      focusNode: RovingFocusGroup.nodeOf(context, rovingId),
      shape: const CircleBorder(),
      // The narrow layout's dots sit on the map, where no one colour holds
      // 3:1.
      twoToneRing: true,
      onTap: onTap,
      child: SizedBox.square(
        dimension: WelcomeCarouselControls._dotTarget,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: WelcomeCarouselControls._dotSize,
            width: WelcomeCarouselControls._dotSize,
            decoration: BoxDecoration(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.outlineVariant,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}
