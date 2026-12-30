import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/mode_tips/mode_tip_enum.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_rules.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';

void main() {
  final now = DateTime(2026, 12, 21, 12);

  ModeTipSignals signals({
    int typedMessages = ModeTipRules.typedMessagesBeforeTip,
    int voiceMessages = 0,
    bool hasPro = true,
    bool isLearnerL2 = true,
  }) => ModeTipSignals(
    roomId: '!session:test',
    language: 'es',
    typedMessages: typedMessages,
    voiceMessages: voiceMessages,
    hasPro: hasPro,
    isLearnerL2: isLearnerL2,
  );

  ModeTip? choose(
    ModeTipSignals signals, {
    int voiceMessagesSent = 0,
    int wordsWithEmoji = 0,
    ModeTip? shownHere,
    bool dismissedHere = false,
    DateTime? lastShownAt,
  }) => ModeTipRules.choose(
    signals,
    usage: ModeTipUsage(
      voiceMessagesSent: voiceMessagesSent,
      wordsWithEmoji: wordsWithEmoji,
    ),
    shownHere: shownHere,
    dismissedHere: dismissedHere,
    lastShownAt: lastShownAt,
    now: now,
  );

  test('no tip before the learner has typed enough messages', () {
    expect(
      choose(signals(typedMessages: ModeTipRules.typedMessagesBeforeTip - 1)),
      isNull,
    );
  });

  test('the voice tip comes first once enough messages are typed', () {
    expect(choose(signals()), ModeTip.voiceMessage);
  });

  test('a voice message in this session moves on to the emoji tip', () {
    expect(choose(signals(voiceMessages: 1)), ModeTip.wordEmoji);
  });

  test('the voice tip retires once enough voice messages are sent', () {
    expect(
      choose(signals(), voiceMessagesSent: ModeTipRules.usesToRetireTip),
      ModeTip.wordEmoji,
    );
  });

  test('no tip without Pro, since neither mode earns XP there', () {
    expect(ModeTipRules.isDue(signals(hasPro: false)), isFalse);
    expect(choose(signals(hasPro: false)), isNull);
    expect(choose(signals(hasPro: false, voiceMessages: 1)), isNull);
  });

  test('the emoji tip needs the learner\'s target language', () {
    expect(choose(signals(voiceMessages: 1, isLearnerL2: false)), isNull);
  });

  test('the emoji tip retires once enough words have an emoji', () {
    expect(
      choose(
        signals(voiceMessages: 1),
        wordsWithEmoji: ModeTipRules.usesToRetireTip,
      ),
      isNull,
    );
  });

  test('a new session waits out the cooldown', () {
    final recent = now.subtract(ModeTipRules.cooldown ~/ 2);
    expect(choose(signals(), lastShownAt: recent), isNull);
    final old = now.subtract(ModeTipRules.cooldown);
    expect(choose(signals(), lastShownAt: old), ModeTip.voiceMessage);
  });

  test('the session that showed a tip keeps it through the cooldown', () {
    expect(
      choose(signals(), shownHere: ModeTip.voiceMessage, lastShownAt: now),
      ModeTip.voiceMessage,
    );
  });

  test('a session never switches to a second tip', () {
    expect(
      choose(
        signals(voiceMessages: 1),
        shownHere: ModeTip.voiceMessage,
        lastShownAt: now.subtract(ModeTipRules.cooldown * 2),
      ),
      isNull,
    );
  });

  test('a closed tip does not come back in its session', () {
    expect(
      choose(signals(), shownHere: ModeTip.voiceMessage, dismissedHere: true),
      isNull,
    );
  });
}
