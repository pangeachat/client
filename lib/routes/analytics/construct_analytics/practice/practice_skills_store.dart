import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The exercise types a learner keeps on for vocab and for grammar practice,
/// chosen on the start page and kept on this device. Logging out erases the box (it is in
/// PangeaController's storage keys), so the next account starts with every
/// type on. See practice-exercises.instructions.md, "Start page".
class PracticeSkillsStore {
  static const String storageKey = 'practice_skills_storage';
  static const String _vocabTypesKey = 'vocab_types';

  /// Where the vocab choice was kept, by skill name, before emoji choice.
  static const String _oldVocabSkillsKey = 'vocab_skills';
  static const Map<String, PracticeExerciseTypeEnum> _oldVocabSkills = {
    'reading': PracticeExerciseTypeEnum.lemmaMeaning,
    'hearing': PracticeExerciseTypeEnum.lemmaAudio,
    'speaking': PracticeExerciseTypeEnum.readAloud,
  };

  static const String _grammarTypesKey = 'grammar_types';
  static const String _sizeKey = 'session_size';

  /// What a vocab session can practice, in the order of the start page's
  /// tiles.
  static const Set<PracticeExerciseTypeEnum> vocabTypes = {
    PracticeExerciseTypeEnum.lemmaMeaning,
    PracticeExerciseTypeEnum.lemmaEmoji,
    PracticeExerciseTypeEnum.lemmaAudio,
    PracticeExerciseTypeEnum.readAloud,
  };

  /// What a grammar session can practice: grammar names and the learner's
  /// own corrections.
  static const Set<PracticeExerciseTypeEnum> grammarTypes = {
    PracticeExerciseTypeEnum.grammarCategory,
    PracticeExerciseTypeEnum.grammarError,
  };

  static GetStorage get _storage => GetStorage(storageKey);

  /// The learner's last vocab choice, or every type when they have never
  /// chosen. A choice made before emoji choice existed keeps what it turned
  /// off, with emoji choice on, since the learner was never asked about it.
  static Future<Set<PracticeExerciseTypeEnum>> load() async {
    await GetStorage.init(storageKey);
    final old = _storage.read(_oldVocabSkillsKey);
    if (_storage.read(_vocabTypesKey) == null && old is List) {
      final kept = {for (final name in old) ?_oldVocabSkills[name]};
      if (kept.isNotEmpty) {
        return {...kept, PracticeExerciseTypeEnum.lemmaEmoji};
      }
    }
    return _load(_vocabTypesKey, vocabTypes);
  }

  /// The learner's last grammar choice, or both types when they have never
  /// chosen.
  static Future<Set<PracticeExerciseTypeEnum>> loadGrammar() =>
      _load(_grammarTypesKey, grammarTypes);

  static Future<void> save(Set<PracticeExerciseTypeEnum> types) =>
      _save(_vocabTypesKey, [for (final t in types) t.name]);

  static Future<void> saveGrammar(Set<PracticeExerciseTypeEnum> types) =>
      _save(_grammarTypesKey, [for (final t in types) t.name]);

  static Future<Set<PracticeExerciseTypeEnum>> _load(
    String key,
    Set<PracticeExerciseTypeEnum> all,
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
    final chosen = all.where((t) => stored.contains(t.name)).toSet();
    return chosen.isEmpty ? all : chosen;
  }

  /// How many exercises the learner last asked for, shared by vocab and
  /// grammar.
  static Future<int> loadSize() async {
    await GetStorage.init(storageKey);
    final stored = _storage.read(_sizeKey);
    if (stored == null) return AnalyticsPracticeConstants.practiceGroupSize;
    if (stored is! int) {
      ErrorHandler.logError(
        e: 'Unexpected stored practice size',
        data: {'stored': stored.toString()},
      );
      return AnalyticsPracticeConstants.practiceGroupSize;
    }
    const step = AnalyticsPracticeConstants.groupSizeStep;
    return ((stored / step).ceil() * step).clamp(
      step,
      AnalyticsPracticeConstants.maxGroupSize,
    );
  }

  static Future<void> saveSize(int size) => _save(_sizeKey, size);

  /// A failed write is reported and the session still uses the choice; only
  /// the next session forgets it.
  static Future<void> _save(String key, Object value) async {
    try {
      await GetStorage.init(storageKey);
      await _storage.write(key, value);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'key': key, 'value': '$value'});
    }
  }
}
