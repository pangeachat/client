import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

/// The bin at the start of the recording row. It fills in and grows as a held
/// press slides toward it.
class RecordingCancelButton extends StatelessWidget {
  final VoidCallback? onPressed;

  /// How close a held press is to canceling, 0 to 1.
  final double slide;

  const RecordingCancelButton({
    required this.onPressed,
    this.slide = 0,
    super.key,
  });

  static const double _growth = 0.25;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Transform.scale(
      scale: 1 + _growth * slide,
      child: IconButton(
        tooltip: L10n.of(context).cancel,
        icon: const Icon(Icons.delete_outlined),
        style: IconButton.styleFrom(
          foregroundColor: colors.error,
          backgroundColor: colors.errorContainer.withValues(alpha: slide),
        ).copyWith(side: FocusRingTapTarget.ringSideProperty(context)),
        onPressed: onPressed,
      ),
    );
  }
}
