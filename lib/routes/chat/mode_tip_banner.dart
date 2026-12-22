import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_enum.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_rules.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_store.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// The line above an activity's composer that points the learner to a way
/// of earning XP they are not using. Design: activity-session.instructions.md,
/// "Voice and emoji tips".
class ModeTipBanner extends StatefulWidget {
  /// Null outside an activity the learner is playing.
  final ModeTipSignals? signals;

  /// The tip stands aside while the learner is writing or recording.
  final ValueListenable<TextEditingValue> composer;
  final bool isRecording;

  /// Reads how much the learner has used each mode in the session's language.
  final Future<ModeTipUsage> Function(ModeTipSignals signals) readUsage;

  const ModeTipBanner({
    super.key,
    required this.signals,
    required this.composer,
    required this.isRecording,
    this.readUsage = ModeTipUsageRepo.read,
  });

  @override
  State<ModeTipBanner> createState() => ModeTipBannerState();
}

class ModeTipBannerState extends State<ModeTipBanner> {
  ModeTip? _tip;

  /// Bumped by every resolve, so a stale one that finishes late is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ModeTipBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signals != widget.signals) _resolve();
  }

  Future<void> _resolve() async {
    final generation = ++_generation;
    final signals = widget.signals;
    if (signals == null || !ModeTipRules.isDue(signals)) {
      _setTip(null);
      return;
    }

    try {
      await ModeTipStore.ready;
      final usage = await widget.readUsage(signals);
      if (!mounted || generation != _generation) return;

      final shownHere = ModeTipStore.shownIn(signals.roomId);
      final now = DateTime.now();
      final tip = ModeTipRules.choose(
        signals,
        usage: usage,
        shownHere: shownHere,
        dismissedHere: ModeTipStore.isDismissedIn(signals.roomId),
        lastShownAt: ModeTipStore.lastShownAt,
        now: now,
      );
      if (tip != null && shownHere == null) {
        await ModeTipStore.markShown(signals.roomId, tip, now);
        if (!mounted || generation != _generation) return;
      }
      // The learner used the mode the tip pointed to. Recorded like a close,
      // so the tip stays away when a reopened chat has not loaded the message
      // that did it.
      if (tip == null && shownHere != null) {
        await ModeTipStore.dismiss(signals.roomId);
        if (!mounted || generation != _generation) return;
      }
      _setTip(tip);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': signals.roomId, 'language': signals.language},
      );
      if (mounted && generation == _generation) _setTip(null);
    }
  }

  void _setTip(ModeTip? tip) {
    if (_tip == tip) return;
    setState(() => _tip = tip);
  }

  void _dismiss() {
    final signals = widget.signals;
    if (signals == null) return;
    ModeTipStore.dismiss(signals.roomId);
    _generation++;
    _setTip(null);
  }

  @override
  Widget build(BuildContext context) {
    final tip = _tip;
    if (tip == null || widget.isRecording) return const SizedBox.shrink();

    return ValueListenableBuilder(
      valueListenable: widget.composer,
      builder: (context, value, _) {
        if (value.text.isNotEmpty) return const SizedBox.shrink();
        final l10n = L10n.of(context);
        return InlineTooltip(
          message: switch (tip) {
            ModeTip.voiceMessage => l10n.modeTipVoiceMessage,
            ModeTip.wordEmoji => l10n.modeTipWordEmoji,
          },
          isClosed: false,
          onClose: _dismiss,
        );
      },
    );
  }
}
