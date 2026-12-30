import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_join_step.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/settings/settings_learning/base_language_change_dialog.dart';
import 'package:fluffychat/routes/settings/settings_learning/p_language_dropdown.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Asks a teacher, over the app, for the language its courses don't give
/// (TeacherLanguagePrompt), and closes with true once it is saved. The app
/// needs a language, so it can't be skipped or dismissed, and it names the
/// account and offers to log out. It starts on the language of the teacher's
/// most recently active course. The language the teacher speaks defaults to
/// the device's, and is asked only when that is the language picked.
class TeacherLanguageDialog extends StatefulWidget {
  final Client client;
  final TaughtCourseAnswers answers;

  const TeacherLanguageDialog({
    super.key,
    required this.client,
    required this.answers,
  });

  @override
  State<TeacherLanguageDialog> createState() => _TeacherLanguageDialogState();
}

class _TeacherLanguageDialogState extends State<TeacherLanguageDialog> {
  LanguageModel? _target;
  LanguageModel? _base;
  bool _askBase = false;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _target = widget.answers.latestLanguage;
    _base =
        PLanguageStore.byLangCode(
          widget.client.savedUserSettings?.sourceLanguage ?? '',
        ) ??
        CourseJoinStep.deviceLanguage;
    _askBaseIfPicked();
  }

  static bool _same(LanguageModel? a, LanguageModel? b) =>
      a != null && b != null && a.langCodeShort == b.langCodeShort;

  /// Once the default language the teacher speaks is the one picked, asks for
  /// it, and keeps asking.
  void _askBaseIfPicked() {
    if (_askBase || !_same(_base, _target)) return;
    _askBase = true;
    _base = null;
  }

  void _setTarget(LanguageModel language) => setState(() {
    _target = language;
    _failed = false;
    _askBaseIfPicked();
  });

  void _setBase(LanguageModel language) => setState(() {
    _base = language;
    _failed = false;
  });

  /// The app's menus follow the language the teacher speaks, so a pick that
  /// switches them is confirmed first, as everywhere it is picked (#9410).
  Future<bool> _confirmBase(LanguageModel language) async =>
      LocaleProvider.localeFromLangCode(language.langCode) ==
          Localizations.localeOf(context) ||
      await BaseLanguageChangeDialog.confirm(context, language);

  bool get _canSave =>
      _target != null && _base != null && !_same(_base, _target) && !_saving;

  Future<void> _save() async {
    final base = _base!;
    final target = _target!;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.answers.saveLanguages(base: base, target: target);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e, s) {
      // silent-ok: a save cut off by logging out has no account left to save
      // to, and logging out leaves the app (repos-and-error-handling
      // .instructions.md).
      if (!widget.client.isLogged()) return;
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'base': base.langCode, 'target': target.langCode},
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final languages = MatrixState.pangeaController.pLanguageStore;
    final target = _target;

    return PopScope(
      canPop: false,
      child: Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16.0),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400.0),
          child: SingleChildScrollView(
            // The account line is made for the top of a page, with nothing
            // above it; in a dialog it needs room from the edge.
            padding: const EdgeInsets.only(top: 16.0, bottom: 24.0),
            child: Column(
              spacing: 16.0,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OnboardingAccountLine(client: widget.client),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24.0),
                  child: Column(
                    spacing: 16.0,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The question's name for a screen reader, said when it
                      // opens. Not on iOS, as in AlertDialog: there iOS says
                      // the name, then VoiceOver reads the first line, which in
                      // AlertDialog is the title, so it is heard twice. Here
                      // the account line comes first, so naming it on iOS too
                      // should be safe, but no one has tried it on a device.
                      Semantics(
                        namesRoute: theme.platform != TargetPlatform.iOS,
                        container: true,
                        child: Text(
                          l10n.pickLanguageTeacherStepTitle,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      PLanguageDropdown(
                        languages: languages.targetOptions,
                        initialLanguage: target,
                        onChange: _setTarget,
                        isL2List: true,
                        // Also its name for a screen reader while no language
                        // is picked.
                        decorationText: l10n.targetLanguage,
                        enabled: !_saving,
                      ),
                      if (_askBase)
                        PLanguageDropdown(
                          languages: languages.baseOptions,
                          initialLanguage: _base,
                          onChange: _setBase,
                          confirmChange: _confirmBase,
                          decorationText: l10n.alreadySpeak,
                          error: _same(_base, target)
                              ? l10n.noIdenticalLanguages
                              : null,
                          enabled: !_saving,
                        ),
                      if (_failed)
                        // A live region, so a screen reader says it when it
                        // appears.
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            l10n.oopsSomethingWentWrong,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ElevatedButton(
                        onPressed: _canSave ? _save : null,
                        child: _saving
                            ? const SizedBox.square(
                                dimension: 24.0,
                                child: CircularProgressIndicator.adaptive(),
                              )
                            : Text(
                                target == null
                                    ? l10n.next
                                    : l10n.continueWithLang(
                                        target.getDisplayName(l10n),
                                      ),
                                textAlign: TextAlign.center,
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
