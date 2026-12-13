import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The exercise types a learner keeps on for vocab and for grammar practice,
/// chosen on the start page and kept on this device. Logging out erases the box (it is in
/// PangeaController's storage keys), so the next account starts with every
/// type on. See practice-exercises.instructions.md, "Start page".
class PracticeSkillsStore {
  static const String storageKey = 'practice_skills_storage';
  static const String _vocabSkillsKey = 'vocab_skills';
  static const String _grammarTypesKey = 'grammar_types';

  /// What a vocab session can practice: meaning exercises (reading),
  /// listening, and read-aloud (speaking).
  static const Set<LearningSkillsEnum> vocabSkills = {
    LearningSkillsEnum.reading,
    LearningSkillsEnum.hearing,
    LearningSkillsEnum.speaking,
  };

  /// What a grammar session can practice: grammar names and the learner's
  /// own corrections.
  static const Set<PracticeExerciseTypeEnum> grammarTypes = {
    PracticeExerciseTypeEnum.grammarCategory,
    PracticeExerciseTypeEnum.grammarError,
  };

  static GetStorage get _storage => GetStorage(storageKey);

  /// The learner's last vocab choice, or every type when they have never
  /// chosen.
  static Future<Set<LearningSkillsEnum>> load() =>
      _load(_vocabSkillsKey, vocabSkills, (s) => s.name);

  /// The learner's last grammar choice, or both types when they have never
  /// chosen.
  static Future<Set<PracticeExerciseTypeEnum>> loadGrammar() =>
      _load(_grammarTypesKey, grammarTypes, (t) => t.name);

  static Future<void> save(Set<LearningSkillsEnum> skills) =>
      _save(_vocabSkillsKey, [for (final s in skills) s.name]);

  static Future<void> saveGrammar(Set<PracticeExerciseTypeEnum> types) =>
      _save(_grammarTypesKey, [for (final t in types) t.name]);

  static Future<Set<T>> _load<T>(
    String key,
    Set<T> all,
    String Function(T) nameOf,
  ) async {
    await GetStorage.init(storageKey);
    final stored = _storage.read(key);
    if (stored == null) return all;
    if (stored is! List) {
      ErrorHandler.logError(
        e: 'Unexpected stored practice types',
        data: {'key': key, 'stored': stored.toString()},
      );
      return all;
    }
    final chosen = all.where((t) => stored.contains(nameOf(t))).toSet();
    return chosen.isEmpty ? all : chosen;
  }

  /// A failed write is reported and the session still uses the choice; only
  /// the next session forgets it.
  static Future<void> _save(String key, List<String> names) async {
    try {
      await GetStorage.init(storageKey);
      await _storage.write(key, names);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'key': key, 'types': names});
    }
  }
}
