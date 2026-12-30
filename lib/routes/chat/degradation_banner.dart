import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// What a voice recording has to tell the learner above the recording row, or
/// [none]: its live transcription changed, or it ended by itself.
enum DegradationBannerKind {
  /// Nothing to show — the banner does not mount.
  none,

  /// The relay's PRIMARY provider failed and a runner-up is now serving;
  /// streaming stays fully live (H9b `{"type":"provider","degraded":true}`).
  degradedLive,

  /// Live transcription stopped while recording goes on; the whole recording
  /// is transcribed when it is sent.
  degradedToBatch,

  /// Client-local: the gate does not route the recording's language at all
  /// (D11) — no server round-trip ever happens.
  languageUnsupported,

  /// The recording reached the longest a voice message can be.
  limitReached,

  /// A phone call or another app took the microphone.
  interrupted,

  /// The microphone stopped giving sound.
  microphoneStopped,
}

/// Small dismissible notice above the recording row. The
/// `RecordingController` decides what it says and when it goes.
class DegradationBanner extends StatelessWidget {
  final DegradationBannerKind kind;
  final VoidCallback onDismiss;

  const DegradationBanner({
    required this.kind,
    required this.onDismiss,
    super.key,
  });

  /// What the banner says, also read out when it appears.
  static String? messageOf(
    DegradationBannerKind kind,
    L10n l10n,
  ) => switch (kind) {
    DegradationBannerKind.none => null,
    DegradationBannerKind.degradedLive => l10n.streamingSttDegradedLiveBanner,
    DegradationBannerKind.degradedToBatch => l10n.recordingLiveWordsStopped,
    DegradationBannerKind.languageUnsupported =>
      l10n.streamingSttLanguageUnsupportedBanner,
    DegradationBannerKind.limitReached => l10n.recordingLimitReached,
    DegradationBannerKind.interrupted => l10n.recordingInterrupted,
    DegradationBannerKind.microphoneStopped => l10n.recordingMicrophoneStopped,
  };

  @override
  Widget build(BuildContext context) {
    final message = messageOf(kind, L10n.of(context));
    if (message == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      // Float the notice inset from the input-row edges and lift it with a soft shadow so
      // its edges read as a distinct card on ANY background (the near-white chat surface
      // barely separates a white card + hairline border on its own).
      margin: const EdgeInsets.fromLTRB(6.0, 4.0, 6.0, 8.0),
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerHigh : Colors.white,
        borderRadius: BorderRadius.circular(12.0),
        border: Border.all(color: theme.colorScheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
            blurRadius: 8.0,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            Icons.info_outline,
            size: 18.0,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8.0),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 4.0),
          IconButton(
            tooltip: L10n.of(context).close,
            icon: const Icon(Icons.close, size: 18.0),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32.0, minHeight: 32.0),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
