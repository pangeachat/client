import 'package:fluffychat/features/mode_tips/mode_tip_enum.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';

/// Which tip, if any, an activity session shows above the composer. Design:
/// activity-session.instructions.md, "Voice and emoji tips".
abstract final class ModeTipRules {
  /// Typed messages the learner sends in a session before a tip can show.
  static const typedMessagesBeforeTip = 3;

  /// Uses of a mode after which its tip never shows again: voice messages
  /// sent, or words given an emoji.
  static const usesToRetireTip = 3;

  /// The least time between tips in two different sessions.
  static const cooldown = Duration(days: 1);

  /// Whether the session has gone far enough for a tip to be considered.
  static bool isDue(ModeTipSignals signals) =>
      signals.hasPro && signals.typedMessages >= typedMessagesBeforeTip;

  /// [shownHere] is the tip this session already showed, if any: a session
  /// shows at most one tip, and keeps it until it is closed or no longer
  /// applies. A null result with [shownHere] set means the learner used the
  /// mode, so the caller records the session as finished with tips.
  static ModeTip? choose(
    ModeTipSignals signals, {
    required ModeTipUsage usage,
    required ModeTip? shownHere,
    required bool dismissedHere,
    required DateTime? lastShownAt,
    required DateTime now,
  }) {
    if (dismissedHere || !isDue(signals)) return null;

    final voiceApplies =
        signals.voiceMessages == 0 && usage.voiceMessagesSent < usesToRetireTip;
    final emojiApplies =
        signals.isLearnerL2 && usage.wordsWithEmoji < usesToRetireTip;

    if (shownHere != null) {
      final stillApplies = switch (shownHere) {
        ModeTip.voiceMessage => voiceApplies,
        ModeTip.wordEmoji => emojiApplies,
      };
      return stillApplies ? shownHere : null;
    }

    if (lastShownAt != null && now.difference(lastShownAt) < cooldown) {
      return null;
    }
    if (voiceApplies) return ModeTip.voiceMessage;
    if (emojiApplies) return ModeTip.wordEmoji;
    return null;
  }
}
