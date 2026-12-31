import 'dart:convert';

import 'package:matrix/matrix.dart' show RelationshipTypes;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_repo.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_request_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_routing.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_voice_picks.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class AnalyticsPracticeChoice {
  final String choiceId;
  final String choiceText;
  final String? choiceEmoji;

  const AnalyticsPracticeChoice({
    required this.choiceId,
    required this.choiceText,
    this.choiceEmoji,
  });
}

/// A listening exercise's message cannot be played for one: it is out of
/// reach, or too short or too long to pick words out of. Loading it again
/// would end the same way, so the word needs another message.
class UnusableListeningMessageException implements Exception {
  final String reason;
  const UnusableListeningMessageException(this.reason);

  @override
  String toString() => 'Listening message unusable: $reason';
}

class AnalyticsPracticeDataService {
  final Map<String, Map<String, String>> _choiceTexts = {};
  final Map<String, Map<String, String?>> _choiceEmojis = {};
  final Map<String, PangeaAudioFile> _audioFiles = {};
  final Map<String, String> _audioTranslations = {};

  void clear() {
    _choiceTexts.clear();
    _choiceEmojis.clear();
    _audioFiles.clear();
    _audioTranslations.clear();
  }

  String _getChoiceText(String key, String choiceId, ConstructTypeEnum type) {
    if (type == ConstructTypeEnum.morph) {
      return choiceId;
    }
    if (_choiceTexts.containsKey(key) &&
        _choiceTexts[key]!.containsKey(choiceId)) {
      return _choiceTexts[key]![choiceId]!;
    }
    final cId = ConstructIdentifier.fromString(choiceId);
    return cId?.lemma ?? choiceId;
  }

  String? _getChoiceEmoji(String key, String choiceId, ConstructTypeEnum type) {
    if (type == ConstructTypeEnum.morph) return null;
    return _choiceEmojis[key]?[choiceId];
  }

  PangeaAudioFile? getAudioFile(MultipleChoicePracticeExerciseModel exercise) {
    if (exercise is ReadAloudPracticeExerciseModel) {
      return _audioFiles[_readAloudKey(exercise)];
    }
    if (exercise is! VocabAudioPracticeExerciseModel) return null;
    if (exercise.eventId == null) return null;
    return _audioFiles[exercise.eventId];
  }

  /// Keyed apart from the listening exercise's audio: that one is the whole
  /// message, this one is the sentence as shown.
  String _readAloudKey(ReadAloudPracticeExerciseModel exercise) =>
      'read_aloud_${exercise.storageKey}';

  String? getAudioTranslation(MultipleChoicePracticeExerciseModel exercise) {
    if (exercise is! VocabAudioPracticeExerciseModel) return null;
    if (exercise.eventId == null) return null;
    final translation = _audioTranslations[exercise.eventId];
    return translation;
  }

  List<AnalyticsPracticeChoice> filteredChoices(
    MultipleChoicePracticeExerciseModel exercise,
    ConstructTypeEnum type,
  ) {
    final content = exercise.multipleChoiceContent;
    final choices = content.choices.toList();
    final answer = content.answers.first;
    final filtered = <AnalyticsPracticeChoice>[];

    final seenTexts = <String>{};
    for (final id in choices) {
      final text = _getChoiceText(exercise.storageKey, id, type);

      if (seenTexts.contains(text)) {
        if (id != answer) {
          continue;
        }

        final index = filtered.indexWhere(
          (choice) => choice.choiceText == text,
        );
        if (index != -1) {
          filtered[index] = AnalyticsPracticeChoice(
            choiceId: id,
            choiceText: text,
            choiceEmoji: _getChoiceEmoji(exercise.storageKey, id, type),
          );
        }
        continue;
      }

      seenTexts.add(text);
      filtered.add(
        AnalyticsPracticeChoice(
          choiceId: id,
          choiceText: text,
          choiceEmoji: _getChoiceEmoji(exercise.storageKey, id, type),
        ),
      );
    }

    return filtered;
  }

  void _setLemmaInfo(
    String requestKey,
    Map<String, String> texts,
    Map<String, String?> emojis,
  ) {
    _choiceTexts.putIfAbsent(requestKey, () => {});
    _choiceEmojis.putIfAbsent(requestKey, () => {});

    _choiceTexts[requestKey]!.addAll(texts);
    _choiceEmojis[requestKey]!.addAll(emojis);
  }

  void _setAudioInfo(
    String eventId,
    PangeaAudioFile audioFile,
    String translation,
  ) {
    _audioFiles[eventId] = audioFile;
    _audioTranslations[eventId] = translation;
  }

  /// [offline] reads each meaning from this device instead of fetching it,
  /// for an offline practice session.
  Future<void> prefetchExerciseInfo(
    MultipleChoicePracticeExerciseModel exercise, {
    bool offline = false,
  }) async {
    // Prefetch lemma info for meaning activities before marking ready
    if (exercise is VocabMeaningPracticeExerciseModel) {
      final choices = exercise.multipleChoiceContent.choices.toList();
      if (offline) {
        _setSavedLemmaInfo(exercise.storageKey, choices);
      } else {
        await _prefetchLemmaInfo(exercise.storageKey, choices);
      }
    }

    // An emoji choice is its own text, never a word's id to look up.
    if (exercise is VocabEmojiPracticeExerciseModel) {
      _setLemmaInfo(exercise.storageKey, {
        for (final emoji in exercise.multipleChoiceContent.choices)
          emoji: emoji,
      }, const {});
    }

    // Prefetch audio for audio activities before marking ready
    if (exercise is VocabAudioPracticeExerciseModel) {
      await _prefetchAudioInfo(exercise);
    }

    if (exercise is ReadAloudPracticeExerciseModel) {
      await _prefetchReadAloudAudio(exercise);
    }
  }

  /// The reference audio for a read-aloud item: the sentence as shown, read
  /// by the generated voice and cached per sentence by the TTS repo. The
  /// listening exercise's message audio is not reused because it reads the
  /// whole message, and a trimmed example would not match what is on screen.
  Future<void> _prefetchReadAloudAudio(
    ReadAloudPracticeExerciseModel exercise,
  ) async {
    final userController = MatrixState.pangeaController.userController;
    // Split per accent and picked voice like the rest of playback (#10025),
    // so the cached reference audio does not outlive a change of either.
    final langCode = TtsRouting.playbackLangCode(
      exercise.langCode,
      targetLanguage: userController.userL2Code,
    );
    final request = TextToSpeechRequestModel(
      text: exercise.referenceText,
      tokens: [for (final token in exercise.exampleTokens) token.text],
      langCode: langCode,
      userL1: userController.userL1?.langCode ?? LanguageKeys.unknownLanguage,
      userL2: userController.userL2?.langCode ?? LanguageKeys.unknownLanguage,
      voice: TtsVoicePicks.current(
        langCode,
        hasDeviceVoice: TtsController.hasDeviceVoice,
      ).serverVoice,
    );
    try {
      final result = await TextToSpeechRepo.instance.get(request);
      if (result.isError) {
        Error.throwWithStackTrace(
          result.asError!.error,
          result.asError!.stackTrace,
        );
      }
      final response = result.result!;
      final key = _readAloudKey(exercise);
      _audioFiles[key] = PangeaAudioFile(
        bytes: base64.decode(response.audioContent),
        name: '$key.${response.fileExtension}',
        mimeType: response.mimeType,
        duration: response.durationMillis,
        waveform: response.waveform,
        tokens: response.ttsTokens,
      );
    } catch (e, s) {
      // A failed prefetch drops the item from the session without a trace
      // otherwise, so say so once; the item is then skipped as any other
      // failed generation is.
      await ErrorHandler.logErrorOnce(
        key: 'read_aloud_reference_audio',
        e: e,
        s: s,
        data: {'textLength': exercise.referenceText.length},
        level: SentryLevel.warning,
      );
      rethrow;
    }
  }

  Future<void> _prefetchAudioInfo(
    VocabAudioPracticeExerciseModel exercise,
  ) async {
    final eventId = exercise.eventId;
    final roomId = exercise.roomId;
    if (eventId == null || roomId == null) {
      throw const UnusableListeningMessageException('no_message_id');
    }

    final client = MatrixState.pangeaController.matrixState.client;
    final room = client.getRoomById(roomId);

    if (room == null) {
      throw const UnusableListeningMessageException('room_not_found');
    }

    final event = await room.getEventById(eventId);
    if (event == null) {
      throw const UnusableListeningMessageException('message_not_found');
    }

    final timeline = await room.getTimeline();
    var message = event;
    final originalId = event.relationshipType == RelationshipTypes.edit
        ? event.relationshipEventId
        : null;
    if (originalId != null) {
      // An exercise on an edited message names the edit. Only through the
      // message it edits does the edit read as its new text.
      final original = await room.getEventById(originalId);
      if (original == null) {
        throw const UnusableListeningMessageException(
          'edited_message_not_found',
        );
      }
      message = original;
      timeline.addAggregatedEvent(event);
    }

    final pangeaEvent = PangeaMessageEvent(
      event: message,
      timeline: timeline,
      ownMessage: message.senderId == client.userID,
    );

    final tokens = pangeaEvent.correctedSent?.tokens;
    if (tokens == null) {
      throw const UnusableListeningMessageException('no_tokens');
    }
    if (tokens.length > 25) {
      throw const UnusableListeningMessageException('too_long');
    }

    // Prefetch the audio file
    final audioFile = await pangeaEvent.requestTextToSpeech(exercise.langCode);

    if (audioFile.duration == null || audioFile.duration! <= 2000) {
      throw const UnusableListeningMessageException('too_short');
    }

    // Prefetch the translation
    final translation = await pangeaEvent.requestTranslationByL1();
    _setAudioInfo(eventId, audioFile, translation.bestTranslation);
  }

  /// The saved meaning of every choice. A choice without one fails the
  /// exercise, which practice then skips.
  void _setSavedLemmaInfo(String requestKey, List<String> choiceIds) {
    final texts = <String, String>{};
    final emojis = <String, String?>{};

    for (final id in choiceIds) {
      final cId = ConstructIdentifier.fromString(id);
      if (cId == null) continue;

      final meaning = cId.savedMeaning;
      if (meaning == null) {
        throw Exception("No saved meaning for id $id");
      }

      texts[id] = meaning;
      emojis[id] = cId.savedEmoji;
    }

    _setLemmaInfo(requestKey, texts, emojis);
  }

  Future<void> _prefetchLemmaInfo(
    String requestKey,
    List<String> choiceIds,
  ) async {
    final texts = <String, String>{};
    final emojis = <String, String?>{};

    for (final id in choiceIds) {
      final cId = ConstructIdentifier.fromString(id);
      if (cId == null) continue;

      final res = await cId.getLemmaInfo({});
      if (res.isError) {
        await LemmaInfoRepo.instance.invalidate(cId.lemmaInfoRequest({}));
        throw Exception("Failed to fetch lemma info for id $id");
      }

      texts[id] = res.result!.meaning;
      emojis[id] = res.result!.emoji.firstOrNull;
    }

    _setLemmaInfo(requestKey, texts, emojis);
  }
}
