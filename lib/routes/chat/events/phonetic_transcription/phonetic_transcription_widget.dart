import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_tts_listening_probe.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_builder.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_disambiguation.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_use_case.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/text_loading_shimmer.dart';

/// Fetches the transcription of [text] and renders it as a
/// [PhoneticTranscriptionView].
///
/// The view is split out so a surface that already holds the fetch can feed
/// it directly: the word card runs one [PhoneticTranscriptionBuilder] for the
/// whole card and needs this section's state next to the meaning's, to show a
/// single error when nothing loaded (#8902).
class PhoneticTranscriptionWidget extends StatelessWidget {
  final String text;
  final LanguageModel textLanguage;

  /// POS tag for disambiguation (from PangeaToken, e.g. "VERB").
  final String pos;

  /// Morph features for disambiguation (from PangeaToken).
  final Map<String, String>? morph;

  final TextStyle? style;
  final double? iconSize;
  final Color? iconColor;
  final int? maxLines;

  final VoidCallback? onTranscriptionFetched;
  final ValueNotifier<int>? reloadNotifier;

  /// If true, only show the transcription text without audio controls or hover effects
  final bool textOnly;

  /// The room a pronunciation tap's audio belongs to, or null where there is
  /// none, for the listening measurement in [_handleAudioTap].
  ///
  /// Required despite being nullable, and despite meaning nothing under
  /// [textOnly]. This widget spans surfaces that differ on exactly this point —
  /// the word card in chat sits on a message and has a room, analytics practice
  /// has none — so null has to be a caller's answer rather than the default a
  /// new chat-side caller silently inherits. Getting that wrong does not look
  /// like a bug: the audio still plays and the minutes still count, they simply
  /// stop reaching the course the learner was in.
  final String? roomId;

  /// The lemma this widget's audio covers, for listening exposure.
  ///
  /// Threaded in rather than derived: this widget is handed a surface form, a
  /// POS and morph features, never the construct. Deriving a lemma from the
  /// form would file the hearing under the wrong word, so a caller that does
  /// not know the construct declares an exemption and the default says so.
  final ListeningExposureDeclaration exposure;

  const PhoneticTranscriptionWidget({
    super.key,
    required this.text,
    required this.textLanguage,
    required this.pos,
    required this.roomId,
    this.exposure = const ListeningExposureDeclaration.exempt(
      "caller declared no construct for this pronunciation",
    ),
    this.morph,
    this.style,
    this.iconSize,
    this.iconColor,
    this.maxLines,
    this.onTranscriptionFetched,
    this.reloadNotifier,
    this.textOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    // PT covers isolated words only (design doc §5). Practice hints route
    // whole example sentences through this widget; requesting those spends
    // an LLM call per unique sentence and renders a meaningless chain of
    // per-word transcriptions, so phrases render nothing at all (#8077).
    if (isPhraseSurface(text)) return const SizedBox.shrink();

    return PhoneticTranscriptionBuilder(
      textLanguage: textLanguage,
      text: text,
      reloadNotifier: reloadNotifier,
      builder: (context, controller) => PhoneticTranscriptionView(
        controller: controller,
        text: text,
        textLanguage: textLanguage,
        pos: pos,
        morph: morph,
        style: style,
        iconSize: iconSize,
        iconColor: iconColor,
        maxLines: maxLines,
        textOnly: textOnly,
        roomId: roomId,
        exposure: exposure,
      ),
    );
  }
}

/// The transcription of [text] as [controller] has it: a shimmer while it
/// loads, an error chip when the fetch failed, else the playable
/// transcription(s). Assumes [text] is a single word — the phrase gate lives
/// on [PhoneticTranscriptionWidget].
class PhoneticTranscriptionView extends StatefulWidget {
  final PhoneticTranscriptionBuilderState controller;
  final String text;
  final LanguageModel textLanguage;
  final String pos;
  final Map<String, String>? morph;
  final TextStyle? style;
  final double? iconSize;
  final Color? iconColor;
  final int? maxLines;
  final bool textOnly;

  /// See [PhoneticTranscriptionWidget.roomId].
  final String? roomId;

  /// See [PhoneticTranscriptionWidget.exposure].
  final ListeningExposureDeclaration exposure;

  const PhoneticTranscriptionView({
    super.key,
    required this.controller,
    required this.text,
    required this.textLanguage,
    required this.pos,
    required this.roomId,
    required this.exposure,
    this.morph,
    this.style,
    this.iconSize,
    this.iconColor,
    this.maxLines,
    this.textOnly = false,
  });

  @override
  State<PhoneticTranscriptionView> createState() =>
      _PhoneticTranscriptionViewState();
}

class _PhoneticTranscriptionViewState extends State<PhoneticTranscriptionView> {
  /// Target id of the affordance currently playing, or null. The heteronym
  /// fallback renders one affordance per pronunciation, so a plain bool
  /// can't say which one to mark.
  String? _playingId;

  /// Target id whose backend TTS fetch is in flight — drives the loading
  /// state on the play affordance (#2564). Scoped by target id, see
  /// [TtsLoadingEvent].
  String? _loadingId;

  StreamSubscription<TtsLoadingEvent>? _loadingSubscription;

  String get _baseTargetId => 'phonetic-transcription-${widget.text}-$hashCode';

  @override
  void initState() {
    super.initState();
    _loadingSubscription = TtsController.loadingChoreoStream.stream.listen((
      event,
    ) {
      final targetId = event.targetId;
      if (targetId == null || !targetId.startsWith(_baseTargetId)) return;
      if (mounted) {
        setState(() => _loadingId = event.isLoading ? targetId : null);
      }
    });
  }

  @override
  void dispose() {
    _loadingSubscription?.cancel();
    TtsController.stop(
      text: widget.text,
      langCode: widget.textLanguage.langCode,
      pos: widget.pos,
      morph: widget.morph,
    );
    super.dispose();
  }

  /// Play or stop one affordance. [ttsPhoneme] is set only on the
  /// heteronym-fallback buttons, where each button speaks its own
  /// pronunciation; the single/matched affordance omits it and lets the
  /// controller resolve the phoneme from the PT cache as before.
  Future<void> _handleAudioTap(String targetId, {String? ttsPhoneme}) async {
    if (_playingId == targetId) {
      await TtsController.stop(
        text: widget.text,
        langCode: widget.textLanguage.langCode,
        pos: widget.pos,
        morph: widget.morph,
      );
      if (mounted) setState(() => _playingId = null);
    } else {
      await TtsController.tryToSpeak(
        widget.text,
        context: context,
        targetID: targetId,
        langCode: widget.textLanguage.langCode,
        useCase: TtsUseCase.words,
        room: widget.roomId == null
            ? null
            : MatrixState.pangeaController.matrixState.client.getRoomById(
                widget.roomId!,
              ),
        pos: widget.pos,
        morph: widget.morph,
        ttsPhoneme: ttsPhoneme,
        // Listening category 5 (#104): a WORD the learner asked to hear.
        //
        // The room comes from whichever surface built this widget and is null
        // on the ones that have none — see [PhoneticTranscriptionWidget.roomId].
        // A fresh probe per call: it holds a running measurement.
        listening: DosageTtsListeningProbe(
          category: DosageListeningCategory.wordAudio,
          roomId: widget.roomId,
          // Read live: an account switch or a token refresh mid-playback must
          // not post under a stale identity.
          userId: () => MatrixState.pangeaController.matrixState.client.userID,
          accessToken: () =>
              MatrixState.pangeaController.matrixState.client.accessToken,
        ),
        exposure: widget.exposure,
        onStart: () {
          if (mounted) setState(() => _playingId = targetId);
        },
        onStop: () {
          if (mounted && _playingId == targetId) {
            setState(() => _playingId = null);
          }
        },
      );
    }
  }

  TextStyle? _textStyle(BuildContext context) =>
      widget.style ?? Theme.of(context).textTheme.bodyMedium;

  /// Sized just over the text so the icon reads as part of it rather than a
  /// separate control (#2564 asked for a smaller, more merged play icon).
  double _iconSize(BuildContext context) =>
      widget.iconSize ?? ((_textStyle(context)?.fontSize ?? 14.0) + 4.0);

  /// One playable transcription: text + play/pause icon (or a spinner while
  /// the backend fetch for THIS affordance is in flight), with the tooltip,
  /// hover highlight, and popup anchor scoped to it.
  Widget _playable(
    BuildContext context, {
    required String targetId,
    required String label,
    String? ttsPhoneme,
  }) {
    final isPlaying = _playingId == targetId;
    final isLoading = _loadingId == targetId;
    final iconSize = _iconSize(context);
    return HoverBuilder(
      builder: (context, hovering) {
        return Tooltip(
          message: isPlaying
              ? L10n.of(context).stop
              : L10n.of(context).playAudio,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _handleAudioTap(targetId, ttsPhoneme: ttsPhoneme),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                // The hover wash: the surface's ink at a fifth, so it
                // follows the theme.
                color: hovering
                    ? Theme.of(
                        context,
                      ).colorScheme.onSurface.withAlpha((0.2 * 255).round())
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: CompositedTransformTarget(
                link: MatrixState.pAnyState.layerLinkAndKey(targetId).link,
                child: KeyedSubtree(
                  key: MatrixState.pAnyState.layerLinkAndKey(targetId).key,
                  child: Row(
                    spacing: 4.0,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: _textStyle(context),
                          maxLines: widget.maxLines,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isLoading)
                        SizedBox(
                          width: iconSize - 4.0,
                          height: iconSize - 4.0,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      else
                        Icon(
                          isPlaying ? Icons.pause_outlined : Icons.volume_up,
                          size: iconSize,
                          color:
                              widget.iconColor ??
                              Theme.of(context).iconTheme.color,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.textOnly) {
      return switch (widget.controller.state) {
        AsyncError() => const SizedBox.shrink(),
        AsyncLoaded<PTResponse>(value: final ptResponse) => Text(
          disambiguate(
            ptResponse.pronunciations,
            pos: widget.pos,
            morph: widget.morph,
          ).displayTranscription,
          style: widget.style ?? Theme.of(context).textTheme.bodyMedium,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
        _ => SizedBox(
          width: 30.0,
          height: 16.0,
          child: TextLoadingShimmer(width: 30.0, height: 16.0),
        ),
      };
    }

    final state = widget.controller.state;

    // Only a loaded transcription is playable, so the play affordance —
    // tooltip, hover highlight and tap target — wraps that state alone.
    // While loading there is no pronunciation yet and on failure there
    // never will be; either way the audio icon is absent, so a "Play"
    // tooltip over the shimmer or the error chip promises audio that isn't
    // there (#7843). Padding matches the container below so the layout
    // doesn't shift when the transcription lands.
    if (state is! AsyncLoaded<PTResponse>) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: switch (state) {
          AsyncError(error: final error) =>
            error is UnsubscribedException
                ? ErrorIndicator(
                    message: L10n.of(context).subscribeToUnlockTranscriptions,
                    // From the router, NOT `GoRouterState.of` — the word
                    // card hosting this strip is an `OverlayEntry` on both
                    // of its surfaces (the chat toolbar's word card, an
                    // activity vocab chip's), and an entry sits beside the
                    // route's page in the Navigator's overlay rather than
                    // under it, where `GoRouterState.of` finds no
                    // `ModalRoute` and throws (#8622).
                    onTap: () => context.go(
                      WorkspaceNav.openSettings(
                        GoRouter.of(context).routeInformationProvider.value.uri,
                        page: 'subscription',
                      ),
                    ),
                  )
                : ErrorIndicator(
                    message: L10n.of(context).failedToFetchTranscription,
                    error: error,
                  ),
          _ => const TextLoadingShimmer(width: 125.0, height: 20.0),
        },
      );
    }

    final result = disambiguate(
      state.value.pronunciations,
      pos: widget.pos,
      morph: widget.morph,
    );

    // Undisambiguated heteronym: every pronunciation individually
    // playable with its own tts_phoneme, instead of one slash-joined
    // string whose audio plays an arbitrary reading (design doc §3.3,
    // #2564).
    if (result.isAmbiguous) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (i, pronunciation) in result.all.indexed)
            _playable(
              context,
              targetId: '$_baseTargetId-$i',
              label: pronunciation.transcription,
              ttsPhoneme: pronunciation.ttsPhoneme,
            ),
        ],
      );
    }

    return _playable(
      context,
      targetId: _baseTargetId,
      label: result.displayTranscription,
    );
  }
}
