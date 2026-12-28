/// A v3 Learning Objective (learner-facing: "Mission").
///
/// The statement is read in the learner's resolved display language from
/// choreo's course outline read ([fromOutlineJson]). One the server has not
/// translated yet comes in its original text while it does
/// ([translationPending]; org quests doc § Content access and localization).
/// [fromJson] parses a raw CMS `learning-objectives` row — canonical text — for
/// the places a quest row still embeds one at depth ≥ 1.
class LearningObjective {
  final String id;
  final String objective;
  final String? theme;
  final String? cefr;

  /// [objective] is still the original and its translation is on its way.
  final bool translationPending;

  const LearningObjective({
    required this.id,
    required this.objective,
    this.theme,
    this.cefr,
    this.translationPending = false,
  });

  factory LearningObjective.fromJson(Map<String, dynamic> json) {
    final res = (json['res'] as Map?)?.cast<String, dynamic>() ?? const {};
    final req = (json['req'] as Map?)?.cast<String, dynamic>() ?? const {};
    return LearningObjective(
      id: json['id'] as String,
      objective: (res['objective'] ?? json['objective'] ?? '') as String,
      theme: (res['theme'] ?? req['theme'] ?? json['theme']) as String?,
      cefr: (req['cefr_level'] ?? json['cefr_level']) as String?,
    );
  }

  /// One entry of the outline read's `missions`:
  /// `{lo_id, objective, source_l1, localized, theme, cefr_level, scale_id,
  /// translation_pending}`; the last is absent from an older server.
  /// Null when the entry carries no id or no statement — a malformed entry is
  /// dropped rather than rendered as a blank Mission header.
  static LearningObjective? fromOutlineJson(Map<String, dynamic> json) {
    final id = json['lo_id'];
    final objective = json['objective'];
    if (id is! String || id.isEmpty || objective is! String) return null;
    return LearningObjective(
      id: id,
      objective: objective,
      theme: json['theme'] as String?,
      cefr: json['cefr_level'] as String?,
      translationPending: json['translation_pending'] == true,
    );
  }
}
