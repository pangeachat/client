import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';

/// The button at the end of the recording row: the microphone while the learner
/// holds it, then stop or send. It stays enabled while it waits, doing nothing,
/// because disabling it would drop the keyboard's focus.
class RecordingMainButton extends StatelessWidget {
  final RecordingController controller;
  final FocusNode focusNode;

  const RecordingMainButton({
    required this.controller,
    required this.focusNode,
    super.key,
  });

  static const double _iconSize = 24;

  bool get _isWaiting => switch (controller.phase) {
    RecordingPhase.starting => !controller.isHold,
    RecordingPhase.finishing || RecordingPhase.sending => true,
    _ => false,
  };

  String _label(L10n l10n) => switch (controller.phase) {
    RecordingPhase.starting => l10n.readAloudStarting,
    RecordingPhase.finishing => l10n.loadingPleaseWait,
    RecordingPhase.sending => l10n.recordingSending,
    _ => controller.stopsToCheck ? l10n.stop : l10n.sendAudio,
  };

  IconData get _icon {
    if (controller.isHold) return Icons.mic;
    return controller.stopsToCheck
        ? Icons.stop_circle_outlined
        : Icons.send_outlined;
  }

  void _onPressed() {
    // While the learner holds the microphone, only letting go sends.
    if (controller.isHold) return;
    unawaited(controller.stopsToCheck ? controller.stop() : controller.send());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      focusNode: focusNode,
      tooltip: _label(L10n.of(context)),
      onPressed: _onPressed,
      style: IconButton.styleFrom(
        backgroundColor: theme.bubbleColor,
        foregroundColor: theme.onBubbleColor,
      ).copyWith(side: FocusRingTapTarget.ringSideProperty(context)),
      icon: _isWaiting
          ? SizedBox.square(
              dimension: _iconSize,
              child: CircularProgressIndicator(
                color: theme.onBubbleColor,
                strokeWidth: 3,
              ),
            )
          : Icon(_icon),
    );
  }
}
