/// The Can-Dos the team merged into another. An id saved before its merge is
/// read as the new Can-Do's wherever XP and stars are added up
/// (`CanDoTotals`, `CanDoStars`), and nothing saved is rewritten.
class CanDoMerges {
  final Map<String, String> _newIdByOldId;

  const CanDoMerges(this._newIdByOldId);

  static const CanDoMerges none = CanDoMerges({});

  /// The Can-Do [id] is read as: the one it was merged into, else itself.
  String currentOf(String id) => _newIdByOldId[id] ?? id;
}
