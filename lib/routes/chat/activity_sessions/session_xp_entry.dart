/// One player's line on the session board ([SessionXpBoard]).
class SessionXpEntry {
  final String userId;

  /// Null when the player's app sends none: an older app, or a session
  /// outside the language they are learning.
  final int? xp;

  const SessionXpEntry({required this.userId, required this.xp});

  @override
  bool operator ==(Object other) =>
      other is SessionXpEntry && other.userId == userId && other.xp == xp;

  @override
  int get hashCode => Object.hash(userId, xp);
}
