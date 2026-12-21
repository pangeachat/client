/// What an activity session says about a mode tip: the learner's own
/// messages in it, and whether they can give words an emoji here.
class ModeTipSignals {
  final String roomId;

  /// The activity's target language, short code.
  final String language;

  final int typedMessages;
  final int voiceMessages;

  /// The word card is a paid tool, and emojis are kept for the learner's
  /// target language only.
  final bool canUseWordEmoji;

  const ModeTipSignals({
    required this.roomId,
    required this.language,
    required this.typedMessages,
    required this.voiceMessages,
    required this.canUseWordEmoji,
  });

  @override
  bool operator ==(Object other) =>
      other is ModeTipSignals &&
      other.roomId == roomId &&
      other.language == language &&
      other.typedMessages == typedMessages &&
      other.voiceMessages == voiceMessages &&
      other.canUseWordEmoji == canUseWordEmoji;

  @override
  int get hashCode => Object.hash(
    roomId,
    language,
    typedMessages,
    voiceMessages,
    canUseWordEmoji,
  );
}
