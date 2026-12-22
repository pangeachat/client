import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_tts_listening_probe.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_use_case.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Speaks a word the learner tapped to open its word card. A word card always
/// plays its word on opening, as the chat toolbar does
/// (toolbar-reading-assistance.instructions.md, "When the user taps a word").
/// This is that call for the surfaces that open a card with no message
/// overlay: practice examples, call transcripts and the tutorial bubble.
///
/// Gated like every word tap by the learner's word-audio setting
/// ([TtsUseCase.words]), and counted as listening category 5, a word the
/// learner tapped (#104). [roomId] is null where the word belongs to no room.
void speakTappedWord(PangeaToken token, String langCode, {String? roomId}) {
  TtsController.tryToSpeak(
    token.text.content,
    langCode: langCode,
    useCase: TtsUseCase.words,
    room: roomId == null
        ? null
        : MatrixState.pangeaController.matrixState.client.getRoomById(roomId),
    pos: token.pos,
    morph: token.morph.map((k, v) => MapEntry(k.name, v)),
    // A fresh probe per call: it holds a running measurement. Identity is read
    // live, so a token refresh mid-playback does not post under a stale one.
    listening: DosageTtsListeningProbe(
      category: DosageListeningCategory.wordAudio,
      roomId: roomId,
      userId: () => MatrixState.pangeaController.matrixState.client.userID,
      accessToken: () =>
          MatrixState.pangeaController.matrixState.client.accessToken,
    ),
    exposure: ListeningExposureDeclaration.ofTokens([
      token,
    ], langCode: langCode),
  );
}
