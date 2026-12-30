import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

class CourseFilter {
  final LanguageModel? targetLanguage;
  final LanguageModel? languageOfInstructions;
  final LanguageLevelTypeEnum? cefrLevel;

  /// Every level but this one. Read by the quest search only.
  final LanguageLevelTypeEnum? exceptCefrLevel;

  CourseFilter({
    this.targetLanguage,
    this.languageOfInstructions,
    this.cefrLevel,
    this.exceptCefrLevel,
  });

  Map<String, dynamic> toJson() {
    return {
      "targetLanguage": targetLanguage?.toJson(),
      "languageOfInstructions": languageOfInstructions?.toJson(),
      "cefrLevel": cefrLevel?.string,
      "exceptCefrLevel": exceptCefrLevel?.string,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is CourseFilter &&
        other.targetLanguage == targetLanguage &&
        other.languageOfInstructions == languageOfInstructions &&
        other.cefrLevel == cefrLevel &&
        other.exceptCefrLevel == exceptCefrLevel;
  }

  @override
  int get hashCode =>
      targetLanguage.hashCode ^
      languageOfInstructions.hashCode ^
      cefrLevel.hashCode ^
      exceptCefrLevel.hashCode;
}
