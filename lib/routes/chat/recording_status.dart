import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/live_amplitude_bars.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';

/// The middle of the recording row: how long the recording is and how loud, or
/// what the app is waiting for.
class RecordingStatus extends StatelessWidget {
  final RecordingController controller;

  const RecordingStatus({required this.controller, super.key});

  static String _clock(Duration length) {
    final minutes = length.inMinutes.toString().padLeft(2, '0');
    final seconds = (length.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final waitingFor = switch (controller.phase) {
      RecordingPhase.starting => l10n.readAloudStarting,
      RecordingPhase.sending => l10n.recordingSending,
      _ => null,
    };
    if (waitingFor != null) return Text(waitingFor);
    return ValueListenableBuilder(
      valueListenable: controller.elapsed,
      builder: (context, elapsed, _) => Row(
        children: [
          Text(_clock(elapsed)),
          const SizedBox(width: 8),
          Expanded(
            child: LiveAmplitudeBars(
              amplitudes: controller.amplitudes,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}
