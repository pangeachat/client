import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_cefr_level_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_popup.dart';

class PickLanguageOnboardingStep extends OnboardingStep {
  PickLanguageOnboardingStep({
    required super.client,
    required super.state,
    required super.maxRemainingSteps,
  });

  @override
  double get contentMaxWidth => 840.0;

  @override
  bool get enableGoForward {
    final base = state.baseLanguage;
    final target = state.targetLanguage;
    if (base == null || target == null) return false;
    return true;
  }

  void selectBaseLanguage(LanguageModel? lang) => state.setBaseLanguage(lang);

  void selectTargetLanguage(LanguageModel? lang) =>
      state.setTargetLanguage(lang);

  @override
  String nextStepText(L10n l10n) {
    final target = state.targetLanguage;
    if (target == null) return l10n.next;
    return l10n.continueWithLang(target.getDisplayName(l10n));
  }

  @override
  Future<OnboardingStep?> execute() async {
    final target = state.targetLanguage;
    final base = state.baseLanguage;

    if (target == null || base == null) {
      throw StateError("Target language or base language is null");
    }

    if (base.langCodeShort == target.langCodeShort) {
      throw IdenticalLanguageException();
    }

    final courseLevel = await _taughtCourseLevel(target);

    // The role rides along in case its own save failed: onboarding can't move
    // past this save, so the role is saved before it ends
    // (onboarding.instructions.md § What onboarding reads and saves).
    await state.accountUpdater.updateProfile((profile) {
      return profile.copyWith(
        userSettings: profile.userSettings.copyWith(
          targetLanguage: target.langCode,
          sourceLanguage: base.langCode,
          cefrLevel: courseLevel,
          selfIdentifiedRole: state.userType,
        ),
      );
    });

    if (courseLevel != null) {
      await markLevelSaved();
      return null;
    }

    return PickCefrLevelOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: _pagesAfterLevel,
    );
  }

  /// For an account that already teaches courses, the level of its course in
  /// [target], which ends onboarding here; null asks for it on the level page.
  Future<LanguageLevelTypeEnum?> _taughtCourseLevel(
    LanguageModel target,
  ) async {
    if (!state.fromTaughtCourses) return null;
    return TaughtCourseAnswers(
      client: client,
      courseProvider: state.courseProvider,
      accountUpdater: state.accountUpdater,
    ).levelFor(target);
  }

  /// A joined course adds the joined-course page after the level step, for
  /// learners and teachers alike — see onboarding.instructions.md. An account
  /// that already teaches courses has nothing after it.
  int get _pagesAfterLevel {
    if (state.fromTaughtCourses) return 0;
    if (state.joinedRoomId != null) return 1;
    return switch (state.userType) {
      UserType.student => 0,
      UserType.teacher => 1,
      null => 0,
    };
  }

  @override
  OnboardingStep? skip() {
    throw StateError("Cannot skip language selection onboarding step");
  }
}
