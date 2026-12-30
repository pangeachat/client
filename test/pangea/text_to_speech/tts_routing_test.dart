import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/events/text_to_speech/tts_routing.dart';

// Unit tests for the pure device-vs-backend routing logic.
// Design: client/.github/instructions/word-text-to-speech.instructions.md

Map<String, String> _voice(String name, String locale, {String? quality}) {
  final voice = {'name': name, 'locale': locale};
  if (quality != null) voice['quality'] = quality;
  return voice;
}

void main() {
  group('qualityRank', () {
    test('iOS tiers', () {
      expect(TtsRouting.qualityRank('premium'), 5);
      expect(TtsRouting.qualityRank('enhanced'), 4);
      expect(TtsRouting.qualityRank('default'), 2);
    });

    test('Android tiers (note the spaces)', () {
      expect(TtsRouting.qualityRank('very high'), 5);
      expect(TtsRouting.qualityRank('high'), 4);
      expect(TtsRouting.qualityRank('normal'), 3);
      expect(TtsRouting.qualityRank('low'), 1);
      expect(TtsRouting.qualityRank('very low'), 0);
    });

    test('case-insensitive and unknown/null default to mid', () {
      expect(TtsRouting.qualityRank('ENHANCED'), 4);
      expect(TtsRouting.qualityRank(null), 2);
      expect(TtsRouting.qualityRank(''), 2);
      expect(TtsRouting.qualityRank('something-weird'), 2);
    });

    test('good threshold is enhanced/high and above', () {
      expect(
        TtsRouting.qualityRank('enhanced'),
        greaterThanOrEqualTo(TtsRouting.nativeGoodQualityRank),
      );
      expect(
        TtsRouting.qualityRank('high'),
        greaterThanOrEqualTo(TtsRouting.nativeGoodQualityRank),
      );
      expect(
        TtsRouting.qualityRank('normal'),
        lessThan(TtsRouting.nativeGoodQualityRank),
      );
      expect(
        TtsRouting.qualityRank('default'),
        lessThan(TtsRouting.nativeGoodQualityRank),
      );
    });
  });

  group('isGoodWebVoiceName', () {
    test('matches known-good vendor markers', () {
      expect(TtsRouting.isGoodWebVoiceName('Google Deutsch'), isTrue);
      expect(
        TtsRouting.isGoodWebVoiceName('Microsoft Seraphina Online (Natural)'),
        isTrue,
      );
      expect(TtsRouting.isGoodWebVoiceName('Anna (Enhanced)'), isTrue);
      expect(TtsRouting.isGoodWebVoiceName('Anna (Premium)'), isTrue);
    });

    test('rejects flat / novelty voices', () {
      expect(TtsRouting.isGoodWebVoiceName('Anna'), isFalse);
      expect(TtsRouting.isGoodWebVoiceName('Helena'), isFalse);
      expect(
        TtsRouting.isGoodWebVoiceName('Grandpa (German (Germany))'),
        isFalse,
      );
    });

    test('is case-insensitive', () {
      expect(TtsRouting.isGoodWebVoiceName('GOOGLE DEUTSCH'), isTrue);
    });
  });

  group('selectVoice — web (name patterns)', () {
    final germanVoices = [
      _voice('Anna', 'de-DE'),
      _voice('Helena', 'de-DE'),
      _voice('Google Deutsch', 'de-DE'),
    ];

    test('picks the good-named voice over flat ones', () {
      final s = TtsRouting.selectVoice(germanVoices, 'de-DE', isWeb: true);
      expect(s.hasVoice, isTrue);
      expect(s.isKnownGood, isTrue);
      expect(s.voice?['name'], 'Google Deutsch');
    });

    test(
      'only flat voices: hasVoice but not known-good, falls to first candidate',
      () {
        final s = TtsRouting.selectVoice(
          [_voice('Anna', 'de-DE'), _voice('Helena', 'de-DE')],
          'de-DE',
          isWeb: true,
        );
        expect(s.hasVoice, isTrue);
        expect(s.isKnownGood, isFalse);
        expect(s.voice?['name'], 'Anna');
      },
    );

    test('no voice for the language', () {
      final s = TtsRouting.selectVoice(germanVoices, 'el-GR', isWeb: true);
      expect(s.hasVoice, isFalse);
      expect(s.isKnownGood, isFalse);
      expect(s.voice, isNull);
    });

    test('matches by base-language prefix and bare code', () {
      expect(
        TtsRouting.selectVoice(germanVoices, 'de', isWeb: true).isKnownGood,
        isTrue,
      );
      expect(
        TtsRouting.selectVoice(germanVoices, 'DE-de', isWeb: true).hasVoice,
        isTrue,
      );
    });

    test('web ignores the quality field entirely', () {
      // A high-quality flat-named voice is still not "good" on web.
      final s = TtsRouting.selectVoice(
        [_voice('Anna', 'de-DE', quality: 'very high')],
        'de-DE',
        isWeb: true,
      );
      expect(s.isKnownGood, isFalse);
    });
  });

  group('selectVoice — native (quality field)', () {
    test('picks highest-quality voice and marks it good', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Anna', 'de-DE', quality: 'default'),
          _voice('Markus', 'de-DE', quality: 'enhanced'),
        ],
        'de-DE',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Markus');
      expect(s.isKnownGood, isTrue);
    });

    test('only low-tier voices: has voice but not good', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Anna', 'de-DE', quality: 'default'),
          _voice('Eddy', 'de-DE', quality: 'low'),
        ],
        'de-DE',
        isWeb: false,
      );
      expect(s.hasVoice, isTrue);
      expect(s.isKnownGood, isFalse);
      expect(s.voice?['name'], 'Anna'); // 'default'(2) outranks 'low'(1)
    });

    test('native ignores the name patterns', () {
      // A Google-named voice with no/low quality is not auto-good on native.
      final s = TtsRouting.selectVoice(
        [_voice('Google Deutsch', 'de-DE', quality: 'low')],
        'de-DE',
        isWeb: false,
      );
      expect(s.isKnownGood, isFalse);
    });
  });

  // #10025: a regional target language is the learner's accent.
  group('playbackLangCode', () {
    test('a regional target language of the same language wins', () {
      expect(
        TtsRouting.playbackLangCode('es', targetLanguage: 'es-MX'),
        'es-MX',
      );
      expect(
        TtsRouting.playbackLangCode('es-ES', targetLanguage: 'es-MX'),
        'es-MX',
      );
      expect(
        TtsRouting.playbackLangCode('ES', targetLanguage: 'es-MX'),
        'es-MX',
      );
    });

    // Choreo swaps in user_l2 on the same rule, so audio saved under this
    // code was made in the voice it names.
    test('a plain target language asks for the default voice', () {
      expect(TtsRouting.playbackLangCode('es', targetLanguage: 'es'), 'es');
      expect(TtsRouting.playbackLangCode('es-MX', targetLanguage: 'es'), 'es');
    });

    test('a script variant follows the target language, as choreo does', () {
      expect(
        TtsRouting.playbackLangCode('zh-Hans', targetLanguage: 'zh-Hant'),
        'zh-Hant',
      );
    });

    test('no known target language leaves the text language alone', () {
      expect(TtsRouting.playbackLangCode('es', targetLanguage: null), 'es');
      expect(TtsRouting.playbackLangCode('es', targetLanguage: 'unk'), 'es');
    });

    test('text in another language keeps its own code', () {
      expect(TtsRouting.playbackLangCode('en', targetLanguage: 'es-MX'), 'en');
    });
  });

  group('activityAccent (#10025)', () {
    bool offered(String code) => code == 'es-MX';

    test('a plain target becomes the offered regional language', () {
      expect(
        TtsRouting.activityAccent(
          'es',
          activityCountry: 'mx',
          isOffered: offered,
        ),
        'es-MX',
      );
    });

    test('a regional target, no country or no offered variant keeps it', () {
      for (final (target, country) in [
        ('es-ES', 'MX'),
        ('es', null),
        ('es', 'AR'),
        (null, 'MX'),
        ('unk', 'MX'),
      ]) {
        expect(
          TtsRouting.activityAccent(
            target,
            activityCountry: country,
            isOffered: offered,
          ),
          target,
        );
      }
    });
  });

  group('requestTargetLanguage (#10025)', () {
    test('the target language is sent in the accent playback chose', () {
      expect(
        TtsRouting.requestTargetLanguage('es-MX', targetLanguage: 'es'),
        'es-MX',
      );
      expect(
        TtsRouting.requestTargetLanguage('es-MX', targetLanguage: 'es-MX'),
        'es-MX',
      );
    });

    test('text in another language sends the target language', () {
      expect(
        TtsRouting.requestTargetLanguage('en', targetLanguage: 'es'),
        'es',
      );
      expect(
        TtsRouting.requestTargetLanguage('es', targetLanguage: null),
        'unk',
      );
    });
  });

  group('selectVoice — a regional language (#10025)', () {
    test('native: among known-good voices, the region comes first', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Monica', 'es-ES', quality: 'premium'),
          _voice('Paulina', 'es-MX', quality: 'enhanced'),
        ],
        'es-MX',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Paulina');
      expect(s.isKnownGood, isTrue);
    });

    test('native: a known-good voice from another country beats a poor one '
        'from the region', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Paulina', 'es-MX', quality: 'default'),
          _voice('Monica', 'es-ES', quality: 'enhanced'),
        ],
        'es-MX',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Monica');
      expect(s.isKnownGood, isTrue);
    });

    test('native: below the known-good bar, quality beats the region', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Paulina', 'es-MX', quality: 'low'),
          _voice('Monica', 'es-ES', quality: 'normal'),
        ],
        'es-MX',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Monica');
      expect(s.isKnownGood, isFalse);
    });

    test('native: below the known-good bar, the region settles a tie', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Monica', 'es-ES', quality: 'normal'),
          _voice('Paulina', 'es-MX', quality: 'normal'),
        ],
        'es-MX',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Paulina');
    });

    test('native: without a region, the best voice from any country', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Paulina', 'es-MX', quality: 'enhanced'),
          _voice('Monica', 'es-ES', quality: 'premium'),
        ],
        'es',
        isWeb: false,
      );
      expect(s.voice?['name'], 'Monica');
    });

    test('web: among good-named voices, the region comes first', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Google español', 'es-ES'),
          _voice('Google español de Estados Unidos', 'es-US'),
        ],
        'es-US',
        isWeb: true,
      );
      expect(s.voice?['name'], 'Google español de Estados Unidos');
      expect(s.isKnownGood, isTrue);
    });

    test('web: a good-named voice from another country beats a flat one '
        'from the region', () {
      final s = TtsRouting.selectVoice(
        [_voice('Paulina', 'es-MX'), _voice('Google español', 'es-ES')],
        'es-MX',
        isWeb: true,
      );
      expect(s.voice?['name'], 'Google español');
      expect(s.isKnownGood, isTrue);
    });

    test('web: with only flat voices, the region still comes first', () {
      final s = TtsRouting.selectVoice(
        [_voice('Monica', 'es-ES'), _voice('Paulina', 'es-MX')],
        'es-MX',
        isWeb: true,
      );
      expect(s.voice?['name'], 'Paulina');
      expect(s.isKnownGood, isFalse);
    });
  });

  group('useBackend', () {
    const good = TtsVoiceSelection(
      voice: {'name': 'Google Deutsch', 'locale': 'de-DE'},
      isKnownGood: true,
      hasVoice: true,
    );
    const flat = TtsVoiceSelection(
      voice: {'name': 'Anna', 'locale': 'de-DE'},
      isKnownGood: false,
      hasVoice: true,
    );
    const none = TtsVoiceSelection(
      voice: null,
      isKnownGood: false,
      hasVoice: false,
    );

    test('known-good device voice → device, regardless of subscription', () {
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: good,
          isSubscribed: true,
        ),
        isFalse,
      );
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: good,
          isSubscribed: false,
        ),
        isFalse,
      );
    });

    test('flat device voice → backend only if subscribed', () {
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: flat,
          isSubscribed: true,
        ),
        isTrue,
      );
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: flat,
          isSubscribed: false,
        ),
        isFalse,
      );
    });

    test('no device voice → backend only if subscribed', () {
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: none,
          isSubscribed: true,
        ),
        isTrue,
      );
      expect(
        TtsRouting.useBackend(
          hasPhoneme: false,
          selection: none,
          isSubscribed: false,
        ),
        isFalse,
      );
    });

    test(
      'phoneme override → backend if subscribed, even with a good device voice',
      () {
        expect(
          TtsRouting.useBackend(
            hasPhoneme: true,
            selection: good,
            isSubscribed: true,
          ),
          isTrue,
        );
        // free user cannot use backend, so a phoneme request falls through to device
        expect(
          TtsRouting.useBackend(
            hasPhoneme: true,
            selection: good,
            isSubscribed: false,
          ),
          isFalse,
        );
      },
    );
  });

  group('backendTimeout (#8076)', () {
    test('plain word with a device voice keeps the short rescue deadline', () {
      expect(
        TtsRouting.backendTimeout(hasPhoneme: false, hasVoice: true),
        const Duration(seconds: 1),
      );
    });

    test('phoneme playback gets the full deadline', () {
      // The device cannot render the phoneme, so racing a 1s deadline just
      // guarantees the wrong reading whenever the backend is slow.
      expect(
        TtsRouting.backendTimeout(hasPhoneme: true, hasVoice: true),
        const Duration(seconds: 10),
      );
    });

    test('no device voice gets the full deadline', () {
      expect(
        TtsRouting.backendTimeout(hasPhoneme: false, hasVoice: false),
        const Duration(seconds: 10),
      );
    });
  });

  group('allowDeviceFallback (#8076)', () {
    test('plain word with a device voice may fall back', () {
      expect(
        TtsRouting.allowDeviceFallback(hasPhoneme: false, hasVoice: true),
        isTrue,
      );
    });

    test('phoneme playback falls back too, rather than going silent', () {
      // Refusing this made every backend failure total silence for
      // heteronyms (#8076 QA: 还 played nothing on web staging and prod).
      // The correct reading is protected by the full backendTimeout, not by
      // withholding audio when the backend has genuinely failed.
      expect(
        TtsRouting.allowDeviceFallback(hasPhoneme: true, hasVoice: true),
        isTrue,
      );
    });

    test('no device voice, nothing to fall back to', () {
      for (final hasPhoneme in [true, false]) {
        expect(
          TtsRouting.allowDeviceFallback(
            hasPhoneme: hasPhoneme,
            hasVoice: false,
          ),
          isFalse,
          reason: 'hasPhoneme: $hasPhoneme',
        );
      }
    });

    test(
      'a phoneme still never loses the race — it waits the full deadline',
      () {
        // The pairing that makes the fallback safe: by the time fallback is
        // consulted on the phoneme route, 10s have passed, so device audio
        // replaces a real failure rather than a slow success.
        expect(
          TtsRouting.backendTimeout(hasPhoneme: true, hasVoice: true),
          const Duration(seconds: 10),
        );
        expect(
          TtsRouting.allowDeviceFallback(hasPhoneme: true, hasVoice: true),
          isTrue,
        );
      },
    );
  });

  // #10025: the learner's pick wins over the quality bar and the region.
  group('selectVoice — a picked device voice', () {
    for (final isWeb in [false, true]) {
      test(
        'a poor picked voice is chosen and counts as good (web: $isWeb)',
        () {
          final s = TtsRouting.selectVoice(
            [
              _voice('Google español', 'es-ES', quality: 'very high'),
              _voice('Paulina', 'es-MX', quality: 'very low'),
            ],
            'es-ES',
            isWeb: isWeb,
            pickedVoice: 'Paulina',
          );
          expect(s.voice?['name'], 'Paulina');
          expect(s.isKnownGood, isTrue);
        },
      );
    }

    test('a picked voice the device no longer has falls back to Auto', () {
      final s = TtsRouting.selectVoice(
        [_voice('Monica', 'es-ES', quality: 'normal')],
        'es-ES',
        isWeb: false,
        pickedVoice: 'Paulina',
      );
      expect(s.voice?['name'], 'Monica');
      expect(s.isKnownGood, isFalse);
    });

    test('a voice of another language is never picked', () {
      final s = TtsRouting.selectVoice(
        [
          _voice('Amelie', 'fr-FR', quality: 'normal'),
          _voice('Monica', 'es-ES', quality: 'normal'),
        ],
        'es-ES',
        isWeb: false,
        pickedVoice: 'Amelie',
      );
      expect(s.voice?['name'], 'Monica');
    });
  });
}
