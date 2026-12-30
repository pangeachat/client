import 'package:collection/collection.dart';

import 'package:fluffychat/features/languages/language_constants.dart';

/// Result of choosing the best device voice for a language.
///
/// [voice] is the `{name, locale}` to pass to `flutter_tts.setVoice`, or null
/// when the device offers no voice for the language. [isKnownGood] means the
/// voice clears the quality bar so we can skip backend TTS. [hasVoice] is false
/// only when there is no device voice at all.
class TtsVoiceSelection {
  final Map<String, String>? voice;
  final bool isKnownGood;
  final bool hasVoice;

  const TtsVoiceSelection({
    required this.voice,
    required this.isKnownGood,
    required this.hasVoice,
  });
}

/// Pure device-vs-backend routing logic for word-level TTS, with no dependency
/// on `flutter_tts`, the network, or app state, so it is unit-testable.
///
/// See client/.github/instructions/word-text-to-speech.instructions.md for the
/// design (known-good-voice gate, web name patterns, native quality field).
class TtsRouting {
  /// Web-only: voice-name markers that reliably indicate a high-quality voice.
  /// flutter_tts surfaces only the name on web (it drops `quality`,
  /// `localService`, and `voiceURI`), so the name is the sole signal. Broad
  /// vendor conventions, matched case-insensitively as substrings.
  static const List<String> webGoodVoiceNamePatterns = [
    'google', // Chrome network voices, e.g. "Google Deutsch"
    'online (natural)', // Edge neural voices
    '(enhanced)', // downloaded Apple voices
    '(premium)',
  ];

  /// Web-only: specific voice names to never treat as good even if they match a
  /// pattern above. Empty for now; add field-reported bad voices here.
  static const List<String> webExcludedVoiceNames = [];

  /// Native quality rank at/above which a device voice is "known-good" and we
  /// skip backend. iOS `enhanced`/`premium` and Android `high`/`very high`.
  static const int nativeGoodQualityRank = 4;

  /// The language playback asks for when [langCode] is spoken: the learner's
  /// [targetLanguage] when it is the same language (`es-MX` or plain `es` for
  /// Spanish text), else [langCode] unchanged.
  ///
  /// A regional target language is the learner's accent, and a plain one asks
  /// for the default voice, whatever region the text was tagged with (#10025).
  /// This is the rule choreo applies to `user_l2`, so the code sent, the code
  /// saved audio is tagged with and the voice choreo uses agree.
  static String playbackLangCode(
    String langCode, {
    required String? targetLanguage,
  }) {
    if (targetLanguage == null ||
        targetLanguage == LanguageKeys.unknownLanguage) {
      return langCode;
    }
    String base(String code) => code.split('-').first.toLowerCase();
    return base(langCode) == base(targetLanguage) ? targetLanguage : langCode;
  }

  /// The target language Auto speaks in an activity set in [activityCountry]
  /// (an ISO 3166 code, from choreo's activity read): the regional version of
  /// a plain [targetLanguage] for that country, when [isOffered] says the app
  /// offers it (`es` in `MX` is `es-MX`), else [targetLanguage].
  ///
  /// A regional target language is the learner's own accent and is kept
  /// (#10025).
  static String? activityAccent(
    String? targetLanguage, {
    required String? activityCountry,
    required bool Function(String langCode) isOffered,
  }) {
    if (targetLanguage == null ||
        targetLanguage == LanguageKeys.unknownLanguage ||
        targetLanguage.contains('-') ||
        activityCountry == null) {
      return targetLanguage;
    }
    final regional = '$targetLanguage-${activityCountry.toUpperCase()}';
    return isOffered(regional) ? regional : targetLanguage;
  }

  /// The `user_l2` a backend audio request sends: [playbackLangCode] when it is
  /// the learner's [targetLanguage] in some accent, since choreo plays a
  /// request in its `user_l2` when the two share a language; else
  /// [targetLanguage].
  static String requestTargetLanguage(
    String playbackLangCode, {
    required String? targetLanguage,
  }) {
    if (targetLanguage == null ||
        targetLanguage == LanguageKeys.unknownLanguage) {
      return LanguageKeys.unknownLanguage;
    }
    String base(String code) => code.split('-').first.toLowerCase();
    return base(playbackLangCode) == base(targetLanguage)
        ? playbackLangCode
        : targetLanguage;
  }

  /// Pick the best device voice for [langCode] from [voices] (the shape returned
  /// by `flutter_tts.getVoices`). [isWeb] selects the signal: name patterns on
  /// web, the `quality` field on native.
  ///
  /// When [langCode] names a region (`es-MX`), a known-good voice from that
  /// region comes first among known-good voices, and among the rest the region
  /// only settles a tie in quality (#10025). So the region never costs the
  /// learner a better voice, and whether a known-good voice exists, which
  /// gates read-aloud and backend routing, does not depend on it.
  ///
  /// [pickedVoice] names the device voice the learner picked on the Audio page
  /// (#10025). When the device still has it for this language it is chosen
  /// and counts as known-good, whatever its quality: the learner's choice
  /// wins over the quality bar.
  static TtsVoiceSelection selectVoice(
    List<Map<String, String>> voices,
    String langCode, {
    required bool isWeb,
    String? pickedVoice,
  }) {
    final target = langCode.toLowerCase();
    final short = target.split('-').first;
    final candidates = voices.where((v) {
      final loc = (v['locale'] ?? '').toLowerCase();
      return loc == target || (short.isNotEmpty && loc.startsWith(short));
    }).toList();
    bool inRegion(Map<String, String> v) =>
        target.contains('-') && (v['locale'] ?? '').toLowerCase() == target;

    if (candidates.isEmpty) {
      return const TtsVoiceSelection(
        voice: null,
        isKnownGood: false,
        hasVoice: false,
      );
    }

    Map<String, String> key(Map<String, String> v) => {
      'name': v['name'] ?? '',
      'locale': v['locale'] ?? '',
    };

    final picked = pickedVoice == null
        ? null
        : candidates.firstWhereOrNull((v) => v['name'] == pickedVoice);
    if (picked != null) {
      return TtsVoiceSelection(
        voice: key(picked),
        isKnownGood: true,
        hasVoice: true,
      );
    }

    if (isWeb) {
      final good = candidates
          .where((v) => isGoodWebVoiceName(v['name'] ?? ''))
          .toList();
      final pool = good.isNotEmpty ? good : candidates;
      return TtsVoiceSelection(
        voice: key(pool.firstWhereOrNull(inRegion) ?? pool.first),
        isKnownGood: good.isNotEmpty,
        hasVoice: true,
      );
    }

    // Known-good voices: the region, then quality. The rest: quality, then
    // the region.
    int rank(Map<String, String> v) {
      final quality = qualityRank(v['quality']);
      final regional = inRegion(v) ? 1 : 0;
      return quality >= nativeGoodQualityRank
          ? 1000 + regional * 100 + quality
          : quality * 10 + regional;
    }

    candidates.sort((a, b) => rank(b).compareTo(rank(a)));
    final best = candidates.first;
    return TtsVoiceSelection(
      voice: key(best),
      isKnownGood: qualityRank(best['quality']) >= nativeGoodQualityRank,
      hasVoice: true,
    );
  }

  /// Whether the request should go to backend TTS rather than the device.
  ///
  /// A phoneme override needs backend (device can't render phonemes); otherwise
  /// the device is used when it offers a known-good voice. Backend TTS is
  /// Pro-only, so unsubscribed users always stay on device regardless.
  static bool useBackend({
    required bool hasPhoneme,
    required TtsVoiceSelection selection,
    required bool isSubscribed,
  }) {
    if (hasPhoneme) return isSubscribed;
    if (!selection.hasVoice) return isSubscribed;
    if (selection.isKnownGood) return false;
    return isSubscribed;
  }

  /// Deadline for the backend TTS fetch.
  ///
  /// The short deadline exists so a device voice can rescue slow backend
  /// responses. The phoneme path gets the full timeout instead: it is taken
  /// precisely because the device cannot render the phoneme, so racing it
  /// against one second only guarantees the wrong reading whenever the
  /// backend is slow — the "plays huán while showing hái on first tap"
  /// reports in #8076.
  static Duration backendTimeout({
    required bool hasPhoneme,
    required bool hasVoice,
  }) => hasPhoneme || !hasVoice
      ? const Duration(seconds: 10)
      : const Duration(seconds: 1);

  /// Whether a failed backend attempt may fall back to a device voice.
  ///
  /// Yes whenever the device has something to play, phoneme or not. What
  /// protects the phoneme's correct reading is [backendTimeout], not this:
  /// the phoneme route waits the full deadline, so reaching here means the
  /// backend genuinely failed rather than merely lost a one-second race.
  ///
  /// Refusing the fallback on the phoneme route (the first cut of #8076) made
  /// every such failure total silence — QA heard nothing at all for 还 on web
  /// staging and production, while other words were fine because only
  /// heteronyms take this route. An arbitrary reading is a poor outcome;
  /// no audio at all is a worse one, and it reads as the feature being broken.
  static bool allowDeviceFallback({
    required bool hasPhoneme,
    required bool hasVoice,
  }) => hasVoice;

  /// Whether a device utterance that FAILED — never produced audio and was
  /// not stopped by the app — may be rescued by backend TTS. The mirror of
  /// [allowDeviceFallback]: the request must be one that may reach the backend
  /// at all (`allowChoreoPlay`, false for setting-driven read-aloud, which
  /// stays silent by design) and the backend is Pro-only. A cancel is never
  /// rescued; the caller asked for silence.
  static bool allowBackendRescue({
    required bool allowChoreoPlay,
    required bool isSubscribed,
  }) => allowChoreoPlay && isSubscribed;

  static bool isGoodWebVoiceName(String name) {
    final lower = name.toLowerCase();
    if (webExcludedVoiceNames.any((n) => n.toLowerCase() == lower)) {
      return false;
    }
    return webGoodVoiceNamePatterns.any(lower.contains);
  }

  static int qualityRank(String? quality) {
    switch ((quality ?? '').toLowerCase()) {
      case 'premium': // iOS
      case 'very high': // Android
        return 5;
      case 'enhanced': // iOS
      case 'high': // Android
        return 4;
      case 'normal': // Android
        return 3;
      case 'default': // iOS
        return 2;
      case 'low': // Android
        return 1;
      case 'very low': // Android
        return 0;
      default:
        return 2;
    }
  }
}
