import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:country_picker/country_picker.dart';

import 'package:fluffychat/features/instructions/instruction_settings.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/language_service.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_voice_picks.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/gender_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

class LearningSettingsViewModel extends ChangeNotifier {
  late Profile _updatedProfile;
  final VoidCallback? onUpdateProfile;

  LearningSettingsViewModel(Profile profile, {this.onUpdateProfile}) {
    _updatedProfile = profile;
    final userController = MatrixState.pangeaController.userController;
    _profileListeners = [
      userController.settingsUpdateStream.stream.listen(
        (_) => _onProfileSynced(),
      ),
      userController.languageStream.stream.listen((_) => _onProfileSynced()),
    ];
    refreshKnownGoodVoice();
  }

  Timer? _textDebounce;
  late final List<StreamSubscription> _profileListeners;
  bool _hasResetTooltips = false;

  /// Whether this page's pending autocorrect choice is null because a target
  /// language change cleared it, rather than because the learner chose it.
  /// Only the former is restored if the language selection round-trips back.
  bool _autocorrectClearedByLanguageChange = false;
  bool _hasKnownGoodVoice = false;
  bool _disposed = false;

  @override
  void dispose() {
    _textDebounce?.cancel();
    for (final listener in _profileListeners) {
      listener.cancel();
    }
    _disposed = true;
    super.dispose();
  }

  /// The profile also changes from outside this page — the word card's audio
  /// prompt writes the same profile, as do the language-mismatch prompts and
  /// other devices. Adopt what synced so the tiles stop showing the snapshot
  /// this page opened with (#8334).
  void _onProfileSynced() {
    final synced = MatrixState.pangeaController.userController.profile;
    if (synced == _updatedProfile) return;

    // The voice gate is per language and passes for a picked server voice,
    // which playback reads from the synced profile, so either change re-runs
    // it.
    final rerunVoiceGate =
        synced.userSettings.targetLanguage !=
            _updatedProfile.userSettings.targetLanguage ||
        !const MapEquality<String, String>().equals(
          synced.toolSettings.serverVoices,
          _updatedProfile.toolSettings.serverVoices,
        );

    _updatedProfile = synced;
    notifyListeners();

    if (rerunVoiceGate) refreshKnownGoodVoice();
  }

  bool get hasResetTooltips => _hasResetTooltips;

  /// Whether the device offers a known-good voice for the selected target
  /// language. While false, the message-audio toggles render disabled with an
  /// explanatory subtitle (#8664).
  bool get hasKnownGoodVoice => _hasKnownGoodVoice;

  /// Re-runs the known-good-voice gate for the selected target language,
  /// with this page's voice picks, and notifies, so the message-audio toggles
  /// show the device's current state after the learner downloads a voice or
  /// picks one.
  Future<bool> refreshKnownGoodVoice() async {
    final langCode = selectedTargetLanguage?.langCode;
    // This page's server picks, which the synced profile may not hold yet.
    final hasVoice =
        langCode != null &&
        await TtsController.hasKnownGoodVoiceFor(
          langCode,
          serverVoices: _updatedProfile.toolSettings.serverVoices,
        );
    // The engine query outlives a page the learner backs out of.
    if (_disposed) return hasVoice;
    _hasKnownGoodVoice = hasVoice;
    // Always: the query also refreshed the device's voices, which decide
    // whether a picked device voice still shows.
    notifyListeners();
    return hasVoice;
  }

  /// The server voice the learner picked for the selected target language,
  /// or null.
  String? get pickedServerVoice {
    final langCode = selectedTargetLanguage?.langCode;
    return langCode == null
        ? null
        : _updatedProfile.toolSettings.serverVoices[langCode];
  }

  /// The device voice the learner picked on this device for the selected
  /// target language, or null, as it is when the device no longer has that
  /// voice and playback is Auto.
  String? get pickedDeviceVoice {
    final langCode = selectedTargetLanguage?.langCode;
    final name = langCode == null ? null : TtsVoicePicks.deviceVoices[langCode];
    return name != null && TtsController.hasDeviceVoice(name) ? name : null;
  }

  /// Saves the learner's voice for the selected target language (#10025): a
  /// device voice on this device, a server voice in the profile, or neither
  /// for Auto. A device pick leaves the profile's server pick for the
  /// learner's other devices; a server pick or Auto clears this device's pick.
  Future<void> pickVoice({String? deviceVoice, String? serverVoice}) async {
    final langCode = selectedTargetLanguage?.langCode;
    if (langCode == null) return;
    await TtsVoicePicks.setDeviceVoice(langCode, deviceVoice);
    if (deviceVoice == null) {
      final serverVoices = Map<String, String>.from(
        _updatedProfile.toolSettings.serverVoices,
      );
      if (serverVoice == null) {
        serverVoices.remove(langCode);
      } else {
        serverVoices[langCode] = serverVoice;
      }
      _updateProfile(
        _updatedProfile.copyWith(
          toolSettings: _updatedProfile.toolSettings.copyWith(
            serverVoices: serverVoices,
          ),
        ),
      );
    }
    if (_disposed) return;
    notifyListeners();
    // A picked voice passes the read-aloud gate, and Auto may not.
    await refreshKnownGoodVoice();
  }

  bool get haveSettingsChanged {
    final originalProfile = MatrixState.pangeaController.userController.profile;
    return originalProfile != _updatedProfile;
  }

  bool get hasIdenticalLanguages =>
      selectedSourceLanguage?.langCodeShort ==
      selectedTargetLanguage?.langCodeShort;

  Profile get _validProfile {
    if (!hasIdenticalLanguages) return _updatedProfile;
    final originalProfile = MatrixState.pangeaController.userController.profile;
    return _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        targetLanguage: originalProfile.userSettings.targetLanguage,
        sourceLanguage: originalProfile.userSettings.sourceLanguage,
      ),
    );
  }

  LanguageModel? get selectedSourceLanguage {
    return _selectedBaseLanguage ?? LanguageService.systemLanguage;
  }

  LanguageModel? get selectedTargetLanguage {
    return _selectedTargetLanguage ??
        ((selectedSourceLanguage?.langCode != 'en')
            ? PLanguageStore.byLangCode('en')
            : PLanguageStore.byLangCode('es'));
  }

  LanguageModel? get _selectedBaseLanguage =>
      _updatedProfile.userSettings.sourceLanguage != null
      ? PLanguageStore.byLangCode(_updatedProfile.userSettings.sourceLanguage!)
      : null;

  LanguageModel? get _selectedTargetLanguage =>
      _updatedProfile.userSettings.targetLanguage != null
      ? PLanguageStore.byLangCode(_updatedProfile.userSettings.targetLanguage!)
      : null;

  LanguageLevelTypeEnum get cefrLevel => _updatedProfile.userSettings.cefrLevel;

  Country? get country =>
      CountryService().findByName(_updatedProfile.userSettings.country);

  String? get about => _updatedProfile.userSettings.about;

  Profile get updatedProfile => _validProfile;

  GenderEnum get gender => _updatedProfile.userSettings.gender;

  bool get publicProfile => _updatedProfile.userSettings.publicProfile ?? false;

  bool get showDeveloperOptions =>
      _updatedProfile.toolSettings.showDeveloperOptions;

  bool getToolSetting(ToolSetting toolSetting) {
    final toolSettings = _updatedProfile.toolSettings;
    switch (toolSetting) {
      case ToolSetting.autoIGC:
        return toolSettings.autoIGC;
      case ToolSetting.audioWords:
        return _updatedProfile.userSettings.targetLanguage != null &&
            _selectedTargetLanguage != null &&
            toolSettings.audioWords;
      case ToolSetting.audioChoices:
        return _updatedProfile.userSettings.targetLanguage != null &&
            _selectedTargetLanguage != null &&
            toolSettings.audioChoices;
      // Listen First only sequences choice audio, so it reads off wherever
      // that audio cannot play at all. The section additionally disables the
      // tile while the choices toggle itself is off.
      case ToolSetting.listenFirst:
        return _updatedProfile.userSettings.targetLanguage != null &&
            _selectedTargetLanguage != null &&
            toolSettings.listenFirst;
      case ToolSetting.hearItFirst:
        return toolSettings.hearItFirst;
      // Read-aloud is silent without a known-good device voice, so the toggle
      // reads off there whatever the account setting says — otherwise a
      // default-on toggle claims audio the device cannot produce (#8326).
      // The section also disables these tiles in that state (#8664).
      case ToolSetting.audioOnNewMessage:
        return _hasKnownGoodVoice && toolSettings.audioOnNewMessage;
      case ToolSetting.audioOnMessageClick:
        return _hasKnownGoodVoice && toolSettings.audioOnMessageClick;
      case ToolSetting.enableAutocorrect:
        return _updatedProfile.effectiveAutocorrect;
    }
  }

  void _updateProfile(Profile updated) {
    if (updated == _updatedProfile) return;
    _updatedProfile = updated;
    onUpdateProfile?.call();
    notifyListeners();
  }

  void updateToolSetting(ToolSetting toolSetting, bool value) {
    // A deliberate toggle supersedes any clearing a pending language change
    // did, so a later round trip back to the saved language keeps this choice
    // rather than restoring the saved one.
    if (toolSetting == ToolSetting.enableAutocorrect) {
      _autocorrectClearedByLanguageChange = false;
    }
    // Only the changed toggle is passed; copyWith keeps the rest untouched,
    // which matters for autocorrect — passing its resolved value back would
    // turn a never-chosen null into this device's platform default.
    final toolSettings = _updatedProfile.toolSettings;
    final updatedToolSettings = switch (toolSetting) {
      ToolSetting.autoIGC => toolSettings.copyWith(autoIGC: value),
      ToolSetting.audioWords => toolSettings.copyWith(audioWords: value),
      ToolSetting.audioChoices => toolSettings.copyWith(audioChoices: value),
      ToolSetting.listenFirst => toolSettings.copyWith(listenFirst: value),
      ToolSetting.hearItFirst => toolSettings.copyWith(hearItFirst: value),
      ToolSetting.audioOnNewMessage => toolSettings.copyWith(
        audioOnNewMessage: value,
      ),
      ToolSetting.audioOnMessageClick => toolSettings.copyWith(
        audioOnMessageClick: value,
      ),
      ToolSetting.enableAutocorrect => toolSettings.copyWith(
        enableAutocorrect: value,
      ),
    };
    _updateProfile(_updatedProfile.copyWith(toolSettings: updatedToolSettings));
  }

  bool get appLanguageIsTarget =>
      _updatedProfile.userSettings.appLanguageIsTarget;

  void setAppLanguageIsTarget(bool value) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        appLanguageIsTarget: value,
      ),
    );
    _updateProfile(updated);
  }

  void resetInstructionTooltips() {
    final updated = _updatedProfile.copyWith(
      instructionSettings: InstructionSettings(),
    );
    _hasResetTooltips = true;
    _updateProfile(updated);
  }

  /// Whether making [language] the base language would switch the language of
  /// the app's menus, which stay in the target language while the app is
  /// shown in it.
  bool baseLanguageSwitchesAppLanguage(LanguageModel language) {
    final settings = _updatedProfile.userSettings;
    return LocaleProvider.localeFromLangCode(settings.appLanguage) !=
        LocaleProvider.localeFromLangCode(
          settings.copyWith(sourceLanguage: language.langCode).appLanguage,
        );
  }

  void setSelectedLanguage({
    LanguageModel? sourceLanguage,
    LanguageModel? targetLanguage,
  }) {
    Profile updated = _updatedProfile;
    if (sourceLanguage != null && sourceLanguage != selectedSourceLanguage) {
      updated = _updatedProfile.copyWith(
        userSettings: _updatedProfile.userSettings.copyWith(
          sourceLanguage: sourceLanguage.langCode,
        ),
      );
    }

    if (targetLanguage != null && targetLanguage != selectedTargetLanguage) {
      // A device autocorrect choice made for one target language says nothing
      // about the next (target-language-keyboard.instructions.md), so a
      // pending language change clears it for this page's live preview —
      // UserController.updateProfile enforces the same rule on save.
      final saved = MatrixState.pangeaController.userController.profile;
      final choice = Profile.pendingAutocorrectChoice(
        savedLanguage: saved.userSettings.targetLanguage,
        savedChoice: saved.toolSettings.enableAutocorrectChoice,
        pendingChoice: _updatedProfile.toolSettings.enableAutocorrectChoice,
        selectedLanguage: targetLanguage.langCode,
        clearedByLanguageChange: _autocorrectClearedByLanguageChange,
      );
      _autocorrectClearedByLanguageChange =
          targetLanguage.langCode != saved.userSettings.targetLanguage;
      updated = _updatedProfile.copyWith(
        userSettings: _updatedProfile.userSettings.copyWith(
          targetLanguage: targetLanguage.langCode,
        ),
        toolSettings: _updatedProfile.toolSettings.copyWith(
          audioWords: true,
          audioChoices: true,
          enableAutocorrect: choice,
          setEnableAutocorrectNull: choice == null,
        ),
      );
    }

    _updateProfile(updated);
    // The voice gate is per-language, so a new target language re-runs it.
    if (targetLanguage != null) refreshKnownGoodVoice();
  }

  void setGender(GenderEnum? gender) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        gender: gender ?? GenderEnum.unselected,
      ),
    );
    _updateProfile(updated);
  }

  void setPublicProfile(bool isPublic) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        publicProfile: isPublic,
      ),
    );
    _updateProfile(updated);
  }

  void setCefrLevel(LanguageLevelTypeEnum? cefrLevel) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        cefrLevel: cefrLevel ?? LanguageLevelTypeEnum.a1,
      ),
    );
    _updateProfile(updated);
  }

  UserType? get userType => _updatedProfile.userSettings.selfIdentifiedRole;

  void setUserType(UserType type) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        selfIdentifiedRole: type,
      ),
    );
    _updateProfile(updated);
  }

  void setCountry(Country? country) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(
        country: country?.name,
      ),
    );
    _updateProfile(updated);
  }

  void setAbout(String about) {
    final updated = _updatedProfile.copyWith(
      userSettings: _updatedProfile.userSettings.copyWith(about: about),
    );
    _textDebounce?.cancel();
    _textDebounce = Timer(const Duration(milliseconds: 500), () {
      _updateProfile(updated);
    });
  }

  void setShowDeveloperOptions(bool value) {
    final updated = _updatedProfile.copyWith(
      toolSettings: _updatedProfile.toolSettings.copyWith(
        showDeveloperOptions: value,
      ),
    );
    _updateProfile(updated);
  }
}
