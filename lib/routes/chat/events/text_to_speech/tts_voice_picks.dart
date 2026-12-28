import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_routing.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The voice a learner picked on the Audio page for their target language
/// (#10025): a voice of this device, or a server voice. Neither is Auto,
/// which leaves the choice to [TtsRouting].
class TtsVoicePick {
  /// A device voice, by the name the device engine reports.
  final String? deviceVoice;

  /// A server voice, by its short name (`es-MX-Neural2-A`).
  final String? serverVoice;

  const TtsVoicePick({this.deviceVoice, this.serverVoice})
    : assert(deviceVoice == null || serverVoice == null);

  static const auto = TtsVoicePick();

  bool get isAuto => deviceVoice == null && serverVoice == null;
}

/// What one playback speaks: the language it asks for and the learner's pick.
class TtsPlayback {
  /// The language code playback asks for (`es-MX`).
  final String langCode;
  final TtsVoicePick pick;

  const TtsPlayback(this.langCode, this.pick);
}

/// Where the learner's voice picks are kept, and which one applies.
///
/// A device voice is kept on the device, because another device has other
/// voices. A server voice is kept in the profile, so it follows the learner.
class TtsVoicePicks {
  /// The pick that applies when [playbackLangCode] is spoken: the learner's
  /// pick for [targetLanguage] when that is the language being played, and
  /// Auto otherwise. A device pick on this device wins over a server pick in
  /// the profile, unless the device no longer has that voice. A server voice
  /// plays from the server, which is Pro-only, so without Pro a server pick
  /// is Auto.
  static TtsVoicePick resolve({
    required String playbackLangCode,
    required String? targetLanguage,
    required Map<String, String> Function() deviceVoices,
    required bool Function(String name) hasDeviceVoice,
    required Map<String, String> Function() serverVoices,
    required bool Function() isSubscribed,
  }) {
    // Read lazily, in order: most playback is of a language nobody picked a
    // voice for, and needs none of them.
    if (targetLanguage == null || playbackLangCode != targetLanguage) {
      return TtsVoicePick.auto;
    }
    final device = deviceVoices()[targetLanguage];
    if (device != null && hasDeviceVoice(device)) {
      return TtsVoicePick(deviceVoice: device);
    }
    final server = serverVoices()[targetLanguage];
    if (server != null && isSubscribed()) {
      return TtsVoicePick(serverVoice: server);
    }
    return TtsVoicePick.auto;
  }

  /// [resolve] with the signed-in learner's picks. [serverVoices] stands in
  /// for the profile's, for a settings page whose pick has not synced yet.
  static TtsVoicePick current(
    String playbackLangCode, {
    required bool Function(String name) hasDeviceVoice,
    Map<String, String>? serverVoices,
  }) {
    final pangea = MatrixState.pangeaController;
    return resolve(
      playbackLangCode: playbackLangCode,
      targetLanguage: pangea.userController.userL2Code,
      deviceVoices: () => deviceVoices,
      hasDeviceVoice: hasDeviceVoice,
      serverVoices: () =>
          serverVoices ??
          pangea.userController.profile.toolSettings.serverVoices,
      isSubscribed: () =>
          pangea.subscriptionController.showSubscriptionGatedContent,
    );
  }

  /// What playback of [langCode] speaks (#10025): a server voice the learner
  /// picked ([pickFor] the code they would hear) wins; otherwise an activity
  /// set in [activityCountry] speaks in that country's accent when
  /// [targetLanguage] names none and the app offers it ([isOffered]).
  static TtsPlayback playback(
    String langCode, {
    required String? targetLanguage,
    required String? activityCountry,
    required TtsVoicePick Function(String playbackLangCode) pickFor,
    required bool Function(String langCode) isOffered,
  }) {
    final learnerCode = TtsRouting.playbackLangCode(
      langCode,
      targetLanguage: targetLanguage,
    );
    final pick = pickFor(learnerCode);
    // A picked server voice is its own accent. A picked device voice is not
    // skipped: it still plays wherever the device plays (a voice of the
    // language matches whatever its region), and where the server plays
    // instead (the Listen button, a phoneme, a rescue) the learner is in
    // effect on Auto and hears the activity's accent.
    if (pick.serverVoice != null || activityCountry == null) {
      return TtsPlayback(learnerCode, pick);
    }
    final accent = TtsRouting.activityAccent(
      targetLanguage,
      activityCountry: activityCountry,
      isOffered: isOffered,
    );
    return TtsPlayback(
      TtsRouting.playbackLangCode(langCode, targetLanguage: accent),
      pick,
    );
  }

  /// [playback] for the signed-in learner.
  static TtsPlayback forPlayback(
    String langCode, {
    required String? activityCountry,
    required bool Function(String name) hasDeviceVoice,
  }) => playback(
    langCode,
    targetLanguage: MatrixState.pangeaController.userController.userL2Code,
    activityCountry: activityCountry,
    pickFor: (code) => current(code, hasDeviceVoice: hasDeviceVoice),
    isOffered: (code) => PLanguageStore.byLangCode(code) != null,
  );

  /// This device's picks, by target language code.
  static Map<String, String> get deviceVoices {
    final stored = AppSettings.deviceVoicePicks.value;
    try {
      return Map<String, String>.from(jsonDecode(stored) as Map);
    } catch (e, s) {
      // The learner hears Auto until they pick again.
      ErrorHandler.logError(e: e, s: s, data: {'stored': stored});
      return {};
    }
  }

  /// Saves this device's pick for [targetLanguage]; null clears it.
  static Future<void> setDeviceVoice(String targetLanguage, String? name) {
    final picks = deviceVoices;
    if (name == null) {
      picks.remove(targetLanguage);
    } else {
      picks[targetLanguage] = name;
    }
    return AppSettings.deviceVoicePicks.setItem(jsonEncode(picks));
  }
}
