/// What an activity session says about a mode tip: the learner's own
/// messages in it, whether they have Pro, and whether the session is in
/// their target language.
class ModeTipSignals {
  final String roomId;

  /// The activity's target language, short code.
  final String language;

  final int typedMessages;
  final int voiceMessages;

  /// Both tips promise XP that only Pro earns: a voice message counts once
  /// it is transcribed, and the word card that sets emojis is a paid tool.
  final bool hasPro;

  /// Word emojis are kept for the learner's target language only.
  final bool isLearnerL2;

  const ModeTipSignals({
    required this.roomId,
    required this.language,
    required this.typedMessages,
    required this.voiceMessages,
    required this.hasPro,
    required this.isLearnerL2,
  });

  @override
  bool operator ==(Object other) =>
      other is ModeTipSignals &&
      other.roomId == roomId &&
      other.language == language &&
      other.typedMessages == typedMessages &&
      other.voiceMessages == voiceMessages &&
      other.hasPro == hasPro &&
      other.isLearnerL2 == isLearnerL2;

  @override
  int get hashCode => Object.hash(
    roomId,
    language,
    typedMessages,
    voiceMessages,
    hasPro,
    isLearnerL2,
  );
}
