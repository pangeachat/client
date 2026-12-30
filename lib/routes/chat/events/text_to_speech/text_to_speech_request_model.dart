import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/utils/base_request.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';

class TextToSpeechRequestModel extends BaseRequest {
  String text;
  String langCode;
  String userL1;
  String userL2;
  List<PangeaTokenText> tokens;
  String? ttsPhoneme;
  double speakingRate;
  bool? mock;

  /// The server voice the learner picked, by short name (`es-MX-Neural2-A`),
  /// or null for the voice choreo picks (#10025).
  String? voice;

  TextToSpeechRequestModel({
    required this.text,
    required this.langCode,
    required this.userL1,
    required this.userL2,
    required this.tokens,
    this.ttsPhoneme,
    this.speakingRate = 0.85,
    this.mock,
    this.voice,
  });

  @override
  String get storageKey => '$text|$langCode|$ttsPhoneme|$voice';

  @override
  Map<String, dynamic> toJson() => {
    ChoreoConstants.text: text,
    ModelKey.langCode: langCode,
    ModelKey.userL1: userL1,
    ModelKey.userL2: userL2,
    ModelKey.tokens: tokens.map((token) => token.toJson()).toList(),
    if (ttsPhoneme != null) 'tts_phoneme': ttsPhoneme,
    'speaking_rate': speakingRate,
    if (mock != null) ModelKey.mock: mock,
    // Choreo matches the voice by short name and fills in the rest from its
    // own list; it reads the locale to narrow that list.
    if (voice != null)
      'voice_info': {
        'short_name': voice,
        'locale': voice!.split('-').take(2).join('-'),
        'gender': '',
        'local_name': '',
      },
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is TextToSpeechRequestModel &&
        other.text == text &&
        other.langCode == langCode &&
        other.ttsPhoneme == ttsPhoneme &&
        other.voice == voice;
  }

  @override
  int get hashCode =>
      text.hashCode ^ langCode.hashCode ^ ttsPhoneme.hashCode ^ voice.hashCode;
}
