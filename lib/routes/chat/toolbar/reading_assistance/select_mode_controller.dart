import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_response_model.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/select_mode_buttons.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_emoji_setter_mixin.dart';
import 'package:fluffychat/widgets/matrix.dart';

@visibleForTesting
class TranscriptionLoader extends AsyncLoader<SpeechToTextResponseModel> {
  final PangeaMessageEvent messageEvent;
  TranscriptionLoader(this.messageEvent) : super();

  /// The reader's (L1, L2) short codes for the transcription fetch. A test seam
  /// so the loader's `fetch` (which requires tokens) can be driven WITHOUT a
  /// full MatrixState / PangeaController bootstrap; defaults to the live user
  /// settings. Reset in tests via [resetReaderLanguages].
  @visibleForTesting
  static (String, String) Function() readerLanguages = _liveReaderLanguages;

  static (String, String) _liveReaderLanguages() => (
    MatrixState.pangeaController.userController.userL1!.langCodeShort,
    MatrixState.pangeaController.userController.userL2!.langCodeShort,
  );

  @visibleForTesting
  static void resetReaderLanguages() => readerLanguages = _liveReaderLanguages;

  @override
  Future<SpeechToTextResponseModel> fetch() {
    final (l1, l2) = readerLanguages();
    return SelectModeController.requestTokenizedTranscription(
      messageEvent,
      l1,
      l2,
    );
  }
}

class _STTTranslationLoader extends AsyncLoader<String> {
  final PangeaMessageEvent messageEvent;
  _STTTranslationLoader(this.messageEvent) : super();

  @override
  Future<String> fetch() => messageEvent.requestSttTranslation(
    langCode: MatrixState.pangeaController.userController.userL1!.langCode,
    l1Code: MatrixState.pangeaController.userController.userL1!.langCodeShort,
    l2Code: MatrixState.pangeaController.userController.userL2!.langCodeShort,
  );
}

class _AudioLoader extends AsyncLoader<PangeaAudioFile> {
  final PangeaMessageEvent messageEvent;
  _AudioLoader(this.messageEvent) : super();

  @override
  Future<PangeaAudioFile> fetch() async {
    return messageEvent.requestTextToSpeech(
      messageEvent.messageDisplayLangCode,
      MatrixState.pangeaController.userController.voice,
    );
  }
}

typedef _TranslationLoader = ValueNotifier<AsyncState<String>>;

class SelectModeController with LemmaEmojiSetter {
  final PangeaMessageEvent messageEvent;
  final TranscriptionLoader _transcriptLoader;
  final _TranslationLoader _translationLoader;

  final _AudioLoader _audioLoader;
  final _STTTranslationLoader _sttTranslationLoader;

  SelectModeController(this.messageEvent)
    : _transcriptLoader = TranscriptionLoader(messageEvent),
      _translationLoader = _TranslationLoader(AsyncIdle<String>()),
      _audioLoader = _AudioLoader(messageEvent),
      _sttTranslationLoader = _STTTranslationLoader(messageEvent);

  ValueNotifier<SelectMode?> selectedMode = ValueNotifier<SelectMode?>(null);

  FullTextTranslationResponseModel? _lastTranslationResponse;

  // Sometimes the same token is clicked twice. Setting it to the same value
  // won't trigger the notifier, so use the bool for force it to trigger.
  ValueNotifier<(PangeaTokenText?, bool)> playTokenNotifier =
      ValueNotifier<(PangeaTokenText?, bool)>((null, false));

  void dispose() {
    selectedMode.dispose();
    playTokenNotifier.dispose();
    _transcriptLoader.dispose();
    _translationLoader.dispose();
    _sttTranslationLoader.dispose();
    _audioLoader.dispose();
  }

  static List<SelectMode> get _textModes => [
    SelectMode.audio,
    SelectMode.translate,
    SelectMode.practice,
    SelectMode.emoji,
  ];

  static List<SelectMode> get _audioModes => [SelectMode.speechTranslation];

  ValueNotifier<AsyncState<String>> get translationState => _translationLoader;

  ValueNotifier<AsyncState<SpeechToTextResponseModel>> get transcriptionState =>
      _transcriptLoader.state;

  /// The loaded transcription STT the toolbar DISPLAY shows (null until the
  /// transcription loader has loaded). SELECTION reads THIS so display and
  /// selection share EXACTLY ONE token source for the open toolbar -- there is
  /// no parallel cache to go stale.
  SpeechToTextResponseModel? get loadedTranscription => _transcriptLoader.value;

  /// The transcription loader's fetch: tap-to-select needs token spans, so it
  /// requires tokens (repairing a token-less decoupled-send embed by
  /// tokenizing before returning). Extracted so the `requireTokens: true` wiring
  /// is bound by test -- reverting it makes taps dead, and the test goes RED.
  /// An unsent message shows the text it carries: tokens can't be attached to a
  /// message the server doesn't have.
  static Future<SpeechToTextResponseModel> requestTokenizedTranscription(
    PangeaMessageEvent messageEvent,
    String l1Code,
    String l2Code,
  ) => messageEvent.requestSpeechToText(
    l1Code,
    l2Code,
    requireTokens: !messageEvent.event.status.isError,
  );

  /// Resolves the currently-selected audio token from the loader's [loadedStt]
  /// (the ONE token source the display also renders). Null when nothing is
  /// loaded yet (tokens are only tappable once the display has loaded them) or
  /// when no loaded token is currently selected.
  static PangeaToken? selectedAudioToken(
    SpeechToTextResponseModel? loadedStt,
    bool Function(PangeaToken) isSelected,
  ) {
    if (loadedStt == null || loadedStt.transcript.sttTokens.isEmpty) {
      return null;
    }
    return loadedStt.transcript.sttTokens
        .firstWhereOrNull((t) => isSelected(t.token))
        ?.token;
  }

  ValueNotifier<AsyncState<String>> get speechTranslationState =>
      _sttTranslationLoader.state;

  PangeaAudioFile? get audioFile => _audioLoader.value;

  List<SelectMode> allModes({bool enableRefresh = false}) {
    final validTypes = {MessageTypes.Text, MessageTypes.Audio};
    if (!messageEvent.event.status.isSent ||
        messageEvent.event.type != EventTypes.Message ||
        !validTypes.contains(messageEvent.event.messageType)) {
      return [];
    }

    final types = messageEvent.event.messageType == MessageTypes.Text
        ? _textModes
        : _audioModes;

    if (enableRefresh) {
      return [...types, SelectMode.requestRegenerate];
    }

    return types;
  }

  List<SelectMode> readingAssistanceModes({bool enableRefresh = false}) {
    final validTypes = {MessageTypes.Text, MessageTypes.Audio};
    if (!messageEvent.event.status.isSent ||
        messageEvent.event.type != EventTypes.Message ||
        !validTypes.contains(messageEvent.event.messageType)) {
      return [];
    }

    List<SelectMode> modes = [];
    final lang = messageEvent.messageDisplayLangCode.split("-").first;

    final matchesL1 =
        lang ==
        MatrixState.pangeaController.userController.userL1!.langCodeShort;

    final invalidLanguage = PLanguageStore.byLangCode(lang) == null;

    if (messageEvent.event.messageType == MessageTypes.Text) {
      final matchesL2 =
          lang ==
          MatrixState.pangeaController.userController.userL2!.langCodeShort;

      modes = matchesL2
          ? _textModes
          : matchesL1 || invalidLanguage
          ? []
          : [SelectMode.translate];
    } else {
      modes = matchesL1 ? [] : _audioModes;
    }

    if (translationOffByLevel) {
      modes = modes.where((m) => !translationModes.contains(m)).toList();
    }

    if (enableRefresh) {
      modes = [...modes, SelectMode.requestRegenerate];
    }

    return modes;
  }

  /// The modes that translate a message.
  static const translationModes = {
    SelectMode.translate,
    SelectMode.speechTranslation,
  };

  /// Whether this message's session level turns translation off: its
  /// translate buttons show disabled and say so when tapped.
  bool get translationOffByLevel =>
      !messageEvent.room.playLevel.readingTranslationOn;

  bool get isLoading => currentModeStateNotifier?.value is AsyncLoading;

  bool get isShowingExtraContent =>
      (selectedMode.value == SelectMode.translate &&
          _translationLoader.value is AsyncLoaded<String>) ||
      (selectedMode.value == SelectMode.speechTranslation &&
          _sttTranslationLoader.isLoaded) ||
      (selectedMode.value == SelectMode.emoji) ||
      _transcriptLoader.isLoaded ||
      _transcriptLoader.isError;

  ValueNotifier<AsyncState>? get currentModeStateNotifier =>
      modeStateNotifier(selectedMode.value);

  ValueNotifier<AsyncState>? modeStateNotifier(SelectMode? mode) =>
      switch (mode) {
        SelectMode.audio => _audioLoader.state,
        SelectMode.translate => _translationLoader,
        SelectMode.speechTranslation => _sttTranslationLoader.state,
        _ => null,
      };

  void setSelectMode(SelectMode? mode) {
    if (selectedMode.value == mode) return;

    if (mode != null) {
      GoogleAnalytics.messageToolbarAction(mode);
    }

    selectedMode.value = mode;
  }

  void setPlayingToken(PangeaTokenText? token) =>
      playTokenNotifier.value = (token, !playTokenNotifier.value.$2);

  Future<void> fetchAudio() => _audioLoader.load();
  Future<void> fetchTranscription() async {
    // An unsent message's recording isn't on the server, so there is nothing
    // to transcribe unless the message carries its transcript.
    if (messageEvent.event.status.isError &&
        messageEvent.getSpeechToTextLocal() == null) {
      return;
    }
    await _transcriptLoader.load();
  }

  Future<void> fetchSpeechTranslation() => _sttTranslationLoader.load();

  Future<void> fetchTranslation({String? feedback}) async {
    try {
      _translationLoader.value = AsyncLoading();
      GoogleAnalytics.messageTranslate();

      List<LLMFeedbackModel<FullTextTranslationResponseModel>>? feedbackModel;
      if (feedback != null && _lastTranslationResponse != null) {
        feedbackModel = [
          LLMFeedbackModel<FullTextTranslationResponseModel>(
            feedback: feedback,
            content: _lastTranslationResponse!,
            contentToJson: (c) => c.toJson(),
          ),
        ];
      }

      final resp = await messageEvent.requestTranslationByL1(
        feedback: feedbackModel,
      );

      _lastTranslationResponse = resp;
      _translationLoader.value = AsyncLoaded(resp.bestTranslation);
    } catch (e) {
      // The raw error, not a description of it: the error indicator keys its
      // copy on the failure (a 429 shows "wait a moment and try again")
      // (#8705).
      _translationLoader.value = AsyncError(e);
    }
  }
}
