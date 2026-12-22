import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_request_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_response_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_voice_picks.dart';

// #10025: the voice a learner picks on the Audio page.
void main() {
  group('TtsVoicePicks.resolve', () {
    const missingDeviceVoice = 'Gone';

    TtsVoicePick resolve({
      String playbackLangCode = 'es-MX',
      String? targetLanguage = 'es-MX',
      Map<String, String> deviceVoices = const {},
      Map<String, String> serverVoices = const {},
      bool isSubscribed = true,
    }) => TtsVoicePicks.resolve(
      playbackLangCode: playbackLangCode,
      targetLanguage: targetLanguage,
      deviceVoices: () => deviceVoices,
      hasDeviceVoice: (name) => name != missingDeviceVoice,
      serverVoices: () => serverVoices,
      isSubscribed: () => isSubscribed,
    );

    test('nothing picked is Auto', () {
      expect(resolve().isAuto, isTrue);
    });

    test('a device pick on this device wins over a server pick', () {
      final pick = resolve(
        deviceVoices: {'es-MX': 'Paulina'},
        serverVoices: {'es-MX': 'es-MX-Neural2-A'},
      );
      expect(pick.deviceVoice, 'Paulina');
      expect(pick.serverVoice, isNull);
    });

    test('a device pick the device no longer has falls to the server pick', () {
      final pick = resolve(
        deviceVoices: {'es-MX': missingDeviceVoice},
        serverVoices: {'es-MX': 'es-MX-Neural2-A'},
      );
      expect(pick.deviceVoice, isNull);
      expect(pick.serverVoice, 'es-MX-Neural2-A');
    });

    test('a server pick plays for a Pro learner', () {
      final pick = resolve(serverVoices: {'es-MX': 'es-MX-Neural2-A'});
      expect(pick.serverVoice, 'es-MX-Neural2-A');
    });

    test('without Pro a server pick is Auto', () {
      final pick = resolve(
        serverVoices: {'es-MX': 'es-MX-Neural2-A'},
        isSubscribed: false,
      );
      expect(pick.isAuto, isTrue);
    });

    test('a pick is for its own target language only', () {
      expect(
        resolve(
          targetLanguage: 'es',
          playbackLangCode: 'es',
          deviceVoices: {'es-MX': 'Paulina'},
        ).isAuto,
        isTrue,
      );
      expect(
        resolve(
          playbackLangCode: 'fr',
          deviceVoices: {'es-MX': 'Paulina'},
        ).isAuto,
        isTrue,
      );
    });

    test('no target language is Auto', () {
      expect(
        resolve(
          targetLanguage: null,
          deviceVoices: {'es-MX': 'Paulina'},
        ).isAuto,
        isTrue,
      );
    });
  });

  test('the profile keeps server picks across a save', () {
    const settings = UserToolSettings(
      serverVoices: {'es-MX': 'es-MX-Neural2-A'},
    );
    final read = UserToolSettings.fromJson(settings.toJson());
    expect(read.serverVoices, {'es-MX': 'es-MX-Neural2-A'});
    expect(read, settings);
    expect(UserToolSettings.fromJson(const {}).serverVoices, isEmpty);
  });

  group('a server voice in the request', () {
    TextToSpeechRequestModel request({String? voice}) =>
        TextToSpeechRequestModel(
          text: 'hola',
          langCode: 'es-MX',
          userL1: 'en',
          userL2: 'es-MX',
          tokens: const [],
          voice: voice,
        );

    test('is sent as voice_info, with its locale', () {
      final json = request(voice: 'es-MX-Neural2-A').toJson();
      expect(json['voice_info'], {
        'short_name': 'es-MX-Neural2-A',
        'locale': 'es-MX',
        'gender': '',
        'local_name': '',
      });
      expect(request().toJson().containsKey('voice_info'), isFalse);
    });

    test('keeps its cached audio apart from Auto', () {
      expect(
        request(voice: 'es-MX-Neural2-A').storageKey,
        isNot(request().storageKey),
      );
      expect(request(voice: 'es-MX-Neural2-A'), isNot(request()));
    });
  });

  test('saved audio names its voice, and audio saved before has none', () {
    final data = PangeaAudioEventData(
      text: 'hola',
      langCode: 'es-MX',
      tokens: const [],
      voice: 'es-MX-Neural2-A',
    );
    expect(PangeaAudioEventData.fromJson(data.toJson()).voice, data.voice);
    final old = PangeaAudioEventData(
      text: 'hola',
      langCode: 'es-MX',
      tokens: const [],
    ).toJson();
    expect(old.containsKey('voice'), isFalse);
    expect(PangeaAudioEventData.fromJson(old).voice, isNull);
  });
}
