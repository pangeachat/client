/// How much the learner has used each mode across all their sessions.
class ModeTipUsage {
  final int voiceMessagesSent;
  final int wordsWithEmoji;

  const ModeTipUsage({
    required this.voiceMessagesSent,
    required this.wordsWithEmoji,
  });
}
