import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_match.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_recorder.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/live_amplitude_bars.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// One read-aloud item: the sentence, the reference player, the latest take,
/// the mic, and the verdict. Skip and Continue are not here: they sit at
/// the foot of the page in [ReadAloudContinueRow]. See
/// speaking-practice.instructions.md.
///
/// The widget owns the item's [ReadAloudRecorder] and reports upward once:
/// [onRecorded] with whether the target was heard and which words of the
/// recorded take were, on the first full pass or when the tries run out; [onMicUnavailable] when the microphone is refused
/// or absent. More takes after that are the learner comparing, not answering.
class ReadAloudExerciseWidget extends StatefulWidget {
  final ReadAloudPracticeExerciseModel exercise;
  final PangeaAudioFile? referenceAudio;
  final bool hearItFirst;
  final AudioPlaybackSpeedController playbackSpeedController;
  final ReadAloudRecorder Function(List<String> reference) recorderFactory;
  final void Function(bool targetHeard, List<bool> heard) onRecorded;
  final VoidCallback onMicUnavailable;

  /// Shown under the mic, in its third of the item: the item's tip.
  final Widget? footer;

  /// Where the XP burst for this item's answer rises from: the id its uses
  /// are recorded against. The result (check or percentage) is the anchor.
  final String? xpAnchorId;

  const ReadAloudExerciseWidget({
    super.key,
    required this.exercise,
    required this.referenceAudio,
    required this.hearItFirst,
    required this.playbackSpeedController,
    required this.recorderFactory,
    required this.onRecorded,
    required this.onMicUnavailable,
    this.xpAnchorId,
    this.footer,
  });

  @override
  State<ReadAloudExerciseWidget> createState() =>
      _ReadAloudExerciseWidgetState();
}

class _ReadAloudExerciseWidgetState extends State<ReadAloudExerciseWidget> {
  /// Room kept for the take, or the live recording before it: its words
  /// over a player, so the page does not shift as one replaces the other.
  static const double _takeSlotHeight = 96.0;

  /// The least height, without the tip, whose three parts each show an
  /// ordinary item whole.
  static const double _roomyHeight = 512.0;

  /// Kept as the layout changes, so a player is not started over and the mic
  /// keeps its focus.
  final GlobalKey _messageKey = GlobalKey();
  final GlobalKey _takesKey = GlobalKey();
  final GlobalKey _micKey = GlobalKey();

  /// The shape of the faint wave shown before the first take: gentle swells,
  /// more than any panel is wide (the bars show only what fits).
  static final List<double> _unfilledWave = List.generate(
    200,
    (i) => 30.0 + 22.0 * math.sin(i / 2.6) * math.sin(i / 9.0),
  );

  late final ReadAloudRecorder _recorder;
  bool _recorded = false;
  bool _micReported = false;

  /// Remounting the reference player disposes it, which is how a tap on the
  /// mic stops a reference still playing: the reference and the mic never run
  /// together.
  int _referencePlayer = 0;
  late bool _autoplayReference;

  @override
  void initState() {
    super.initState();
    _autoplayReference = widget.hearItFirst && widget.referenceAudio != null;
    _recorder = widget.recorderFactory([
      for (final token in widget.exercise.referenceTokens) token.text.content,
    ]);
    _recorder.addListener(_onRecorder);
  }

  @override
  void dispose() {
    _recorder.removeListener(_onRecorder);
    _recorder.dispose();
    super.dispose();
  }

  bool get _targetHeard {
    final index = widget.exercise.targetIndex;
    return index >= 0 &&
        index < _recorder.heard.length &&
        _recorder.heard[index];
  }

  void _onRecorder() {
    if (_recorder.phase == ReadAloudPhase.done && !_recorded) {
      if (_targetHeard || _recorder.triesLeft <= 0) {
        _recorded = true;
        widget.onRecorded(_targetHeard, List<bool>.of(_recorder.heard));
      }
    }
    if (_recorder.phase == ReadAloudPhase.micUnavailable && !_micReported) {
      _micReported = true;
      widget.onMicUnavailable();
    }
    final settled =
        _recorder.phase == ReadAloudPhase.done ||
        _recorder.phase == ReadAloudPhase.failed;
    if (settled && !_settled) _showResult();
    _settled = settled;
    if (mounted) setState(() {});
  }

  bool _settled = false;

  /// Scrolls to what came of a take, which a short panel keeps below the
  /// message.
  void _showResult() =>
      _scrollTo(_takesKey, ScrollPositionAlignmentPolicy.keepVisibleAtEnd);

  /// Scrolls back to the sentence, which the last take's result may have
  /// scrolled away, so the learner can read it as they record.
  void _showSentence() =>
      _scrollTo(_messageKey, ScrollPositionAlignmentPolicy.keepVisibleAtStart);

  void _scrollTo(GlobalKey part, ScrollPositionAlignmentPolicy policy) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = part.currentContext;
        if (!mounted || target == null) return;
        Scrollable.ensureVisible(
          target,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FluffyThemes.animationDuration,
          alignmentPolicy: policy,
        );
      });

  Future<void> _onMicTap() async {
    if (_recorder.phase == ReadAloudPhase.recording) {
      await _recorder.stop();
      return;
    }
    setState(() {
      _autoplayReference = false;
      _referencePlayer++;
    });
    _showSentence();
    // A tapped word may still be speaking; the mic must not hear the app
    // (speaking-practice.instructions.md: the reference and the mic do not run
    // at once).
    await TtsController.forceStop();
    await _recorder.start();
  }

  /// The sentence, every word styled by whether it has been heard. Gaps
  /// between tokens come from the displayed text, so punctuation and spacing
  /// read exactly as the learner met them.
  ///
  /// Every word opens its word card on a tap, as in every vocab example
  /// ([ExampleMessageWords]), except while the mic is open, where a card
  /// would cover the sentence being read.
  List<InlineSpan> _sentenceSpans(BuildContext context, TextStyle? baseStyle) {
    final exercise = widget.exercise;
    final theme = Theme.of(context);
    final pangea = theme.pangea;
    final chars = exercise.referenceText.characters.toList();
    final base = exercise.exampleMessage.textOffset;
    final lastHeard = _recorder.lastTake?.heard;

    final micOpen =
        _recorder.phase == ReadAloudPhase.starting ||
        _recorder.phase == ReadAloudPhase.recording;
    String overlayId(PangeaToken token) =>
        'read-aloud-word-${identityHashCode(exercise)}-${token.text.offset}';
    // The word the item was built for is not singled out: the learner
    // practises the whole sentence (Will, 2026-12-12).
    bool tappable(PangeaToken token) =>
        !micOpen && isSpokenWord(token.text.content) && token.lemma.saveVocab;
    // The words that open a card, so a tap on one while another's card is
    // open switches cards in one tap ([exampleWordSpan]).
    final run = <ExampleWord>[];
    for (final token in exercise.exampleTokens) {
      if (tappable(token)) {
        run.add((
          token: token,
          overlayId: overlayId(token),
          isTarget: false,
          conceal: false,
          emojiHints: null,
          offline: false,
        ));
      }
    }
    var runIndex = 0;

    final spans = <InlineSpan>[];
    var previousEnd = 0;
    var wordIndex = 0;
    for (final token in exercise.exampleTokens) {
      final isTappable = tappable(token);
      final start = (token.text.offset - base).clamp(0, chars.length);
      final end = (start + token.text.content.characters.length).clamp(
        0,
        chars.length,
      );
      if (start > previousEnd) {
        spans.add(TextSpan(text: chars.sublist(previousEnd, start).join()));
      }
      final isWord = isSpokenWord(token.text.content);
      Color? tint;
      var missed = false;
      var heardNow = false;
      if (isWord) {
        final heard =
            wordIndex < _recorder.heard.length && _recorder.heard[wordIndex];
        // A word the last take missed stays marked through the next take
        // until that take settles it, so the learner sees what to fix as
        // they retry; a word the last take heard waits unmarked.
        final missedBefore =
            lastHeard != null &&
            wordIndex < lastHeard.length &&
            !lastHeard[wordIndex];
        // A soft rounded tint behind the word. The text keeps the bubble's
        // own colour and weight, so it stays readable on every bubble and
        // a word settling does not change its width and move the sentence.
        if (heard) {
          tint = pangea.successGraphic;
          heardNow = true;
        } else if (missedBefore) {
          tint = pangea.warningGraphic;
          missed = true;
        }
        wordIndex++;
      }
      if (isTappable) {
        spans.add(
          exampleWordSpan(
            context: context,
            word: run[runIndex++],
            run: run,
            slice: token.text.content,
            style: baseStyle ?? const TextStyle(),
            langCode: exercise.langCode,
            tint: tint,
            mark: missed
                ? ExampleWordMark.missed
                : heardNow
                ? ExampleWordMark.heard
                : ExampleWordMark.none,
          ),
        );
      } else if (tint != null) {
        spans.add(
          exampleWordWidgetSpan(
            exampleWordTint(
              color: tint,
              mark: missed
                  ? ExampleWordMark.missed
                  : heardNow
                  ? ExampleWordMark.heard
                  : ExampleWordMark.none,
              child: Text(token.text.content, style: baseStyle),
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: token.text.content));
      }
      previousEnd = end > previousEnd ? end : previousEnd;
    }
    if (previousEnd < chars.length) {
      spans.add(TextSpan(text: chars.sublist(previousEnd).join()));
    }
    return joinExamplePunctuation(
      spans,
      style: DefaultTextStyle.of(context).style.merge(baseStyle),
      textDirection: exampleTextDirection(exercise.langCode),
    );
  }

  Widget _xpAnchor(Widget child) {
    final id = widget.xpAnchorId;
    if (id == null) return child;
    final anchor = MatrixState.pAnyState.layerLinkAndKey(id);
    return CompositedTransformTarget(
      key: anchor.key,
      link: anchor.link,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final exercise = widget.exercise;
    final phase = _recorder.phase;
    final take = _recorder.lastTake;
    final reference = widget.referenceAudio;
    final canRecord =
        _recorder.triesLeft > 0 &&
        (phase == ReadAloudPhase.idle ||
            phase == ReadAloudPhase.done ||
            phase == ReadAloudPhase.failed);
    final recording = phase == ReadAloudPhase.recording;
    final starting = phase == ReadAloudPhase.starting;
    // The mic is open or its take is being judged: the live recording holds
    // the take's slot.
    final live = starting || recording || phase == ReadAloudPhase.finalizing;
    final lastTakeIndex = _recorder.takes.length - 1;
    // What came of the last take: a big green check when every word was
    // heard, else the share of the words heard, large, with the tries left
    // under it (Will, 2026-12-13). Screen readers get the sentence.
    final settled = phase == ReadAloudPhase.done && take != null;
    final heardCount = _recorder.heard.where((h) => h).length;
    final heardShare = _recorder.heard.isEmpty
        ? 0.0
        : heardCount / _recorder.heard.length;
    final Widget result = phase == ReadAloudPhase.failed
        ? Text(
            l10n.readAloudTranscribeFailed,
            key: const ValueKey('read_aloud_failed'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          )
        : !settled
        ? const SizedBox(key: ValueKey('read_aloud_no_result'))
        : _recorder.allHeard
        ? Icon(
            Icons.check_circle,
            key: const ValueKey('read_aloud_all_heard'),
            size: 48.0,
            color: theme.pangea.successGraphic,
            semanticLabel: l10n.readAloudHeardAll,
          )
        : Column(
            key: ValueKey('read_aloud_share_$heardCount'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                NumberFormat.percentPattern(
                  Localizations.localeOf(context).toLanguageTag(),
                ).format(heardShare),
                semanticsLabel: l10n.readAloudNotHeard(_recorder.unheardCount),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (!_targetHeard && _recorder.triesLeft > 0)
                Text(
                  l10n.readAloudTriesLeft(_recorder.triesLeft),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          );

    final String micLabel = recording
        ? l10n.readAloudStop
        : starting
        ? l10n.readAloudStarting
        : _recorder.lastTake == null || _recorder.unheardCount == 0
        ? l10n.readAloudRecord
        : l10n.readAloudMicLabel(_recorder.unheardCount);

    final Widget message = KeyedSubtree(
      key: _messageKey,
      // The sentence drawn as the chat drew its message, as every practice
      // example is.
      child: ExampleMessageBubble(
        source: exercise.exampleMessage.source,
        builder: (context, textColor) {
          final style =
              (practiceHasRoom(context)
                      ? practiceExampleStyle(context)
                      : theme.textTheme.titleMedium)
                  ?.copyWith(color: textColor);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            // The player can be wider than the sentence, which then
            // starts at the side its language reads from.
            textDirection: exampleTextDirection(exercise.langCode),
            children: [
              LanguageSemantics(
                langCode: exercise.langCode,
                // The words are buttons, so the sentence is also
                // given whole, to be read in its own voice.
                child: WholeTextSemantics(
                  text: exercise.referenceText,
                  textInButtons: true,
                  child: Builder(
                    builder: (context) {
                      final spans = _sentenceSpans(context, style);
                      final direction = exampleTextDirection(exercise.langCode);
                      if (exampleFlowsRightToLeft(spans, direction)) {
                        return RightToLeftExample(
                          spans: spans,
                          style: DefaultTextStyle.of(
                            context,
                          ).style.merge(style),
                        );
                      }
                      return Text.rich(
                        TextSpan(children: spans),
                        style: style,
                        // The words are widgets, which follow the
                        // ambient direction, so the language sets
                        // it.
                        textDirection: direction,
                      );
                    },
                  ),
                ),
              ),
              // The example's voice sits in its message, as a voice
              // message's player does.
              if (reference != null)
                _ReadAloudPlayer(
                  key: ValueKey('read_aloud_reference_$_referencePlayer'),
                  file: reference,
                  color: textColor,
                  eventId: '${exercise.eventId}_read_aloud_reference',
                  roomId: exercise.roomId ?? '',
                  autoplay: _autoplayReference,
                  playbackSpeedController: widget.playbackSpeedController,
                  listeningCategory: DosageListeningCategory.practiceAudio,
                  exposure: ListeningExposureDeclaration.ofTokens(
                    exercise.exampleTokens,
                    langCode: exercise.langCode,
                  ),
                ),
            ],
          );
        },
      ),
    );
    final Widget takes = KeyedSubtree(
      key: _takesKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12.0,
        children: [
          // One slot for the recording, whose structure never changes
          // so nothing on the page moves: empty before the first take;
          // while the mic is open, the words as they are heard over
          // the bars that move with the voice; then the take, its
          // words in the same place over its player. Each fades into
          // the next (Will, 2026-12-12).
          //
          // Only the latest take is kept: the comparison that helps is
          // with the reference audio, not with earlier tries, and the
          // filled sentence already shows what changed. A plain
          // player, not a message: a take is a recording on this
          // page, never sent. Keyed by its number so a retry gets a
          // fresh player.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _takeSlotHeight),
            child: AnimatedSwitcher(
              duration: FluffyThemes.animationDuration,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, ?current],
              ),
              child: live
                  ? Column(
                      key: const ValueKey('read_aloud_live'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Getting ready is said, not left blank: a
                        // learner who starts on the tap is told to
                        // wait, not cut off.
                        SizedBox(
                          width: double.infinity,
                          child: Text(
                            starting
                                ? l10n.readAloudStarting
                                : _recorder.liveTranscript,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.onSurface,
                              fontStyle: starting ? null : FontStyle.italic,
                            ),
                          ),
                        ),
                        // The height of a take's player, so the bars
                        // fade into it in place.
                        SizedBox(
                          width: 240.0,
                          height: _ReadAloudPlayer.playerHeight,
                          child: LiveAmplitudeBars(
                            amplitudes: _recorder.liveAmplitudes,
                            color: theme.colorScheme.primary,
                            alignment: MainAxisAlignment.center,
                          ),
                        ),
                      ],
                    )
                  : lastTakeIndex >= 0 &&
                        _recorder.takes[lastTakeIndex].wav != null
                  ? KeyedSubtree(
                      key: ValueKey('read_aloud_take_$lastTakeIndex'),
                      child: Builder(
                        builder: (context) {
                          final i = lastTakeIndex;
                          return _ReadAloudPlayer(
                            file: PangeaAudioFile(
                              bytes: _recorder.takes[i].wav!,
                              name: 'read_aloud_take_$i.wav',
                              mimeType: 'audio/wav',
                              duration:
                                  _recorder.takes[i].duration.inMilliseconds,
                              waveform: _recorder.takes[i].waveform,
                              tokens: null,
                            ),
                            color: theme.colorScheme.onSurface,
                            eventId: '${exercise.eventId}_read_aloud_take_$i',
                            roomId: exercise.roomId ?? '',
                            autoplay: false,
                            playbackSpeedController:
                                widget.playbackSpeedController,
                            // The learner's own voice is not exposure to the words, and
                            // no listening category: hearing a take back is not
                            // listening, like replaying one's own voice message.
                            exposure: const ListeningExposureDeclaration.exempt(
                              'the learner hearing their own read-aloud recording',
                            ),
                            heardTranscript: _recorder.takes[i].transcript,
                          );
                        },
                      ),
                    )
                  // Before the first take, a faint wave marks where
                  // the recording will appear, in the bars' place, so
                  // the middle of the page is not a hole (Will,
                  // 2026-12-12).
                  : Column(
                      key: const ValueKey('read_aloud_no_take'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('', style: theme.textTheme.titleMedium),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24.0),
                          child: SizedBox(
                            width: double.infinity,
                            height: _ReadAloudPlayer.playerHeight,
                            child: ExcludeSemantics(
                              child: LiveAmplitudeBars(
                                amplitudes: _unfilledWave,
                                color: theme.colorScheme.onSurface.withAlpha(
                                  40,
                                ),
                                alignment: MainAxisAlignment.center,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          // What came of the take, on a line that is always kept so
          // its words fade in without pushing anything.
          _xpAnchor(
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48.0),
              child: AnimatedSwitcher(
                duration: FluffyThemes.animationDuration,
                child: result,
              ),
            ),
          ),
        ],
      ),
    );
    final Widget mic = SizedBox(
      key: _micKey,
      width: 72.0,
      height: 72.0,
      child: PracticeFocusTarget.choices(
        child: PracticeFocusRing(
          builder: (context, ring) => IconButton.filled(
            iconSize: 36.0,
            tooltip: micLabel,
            onPressed: canRecord || recording ? _onMicTap : null,
            icon: switch (phase) {
              ReadAloudPhase.recording => const Icon(Icons.stop),
              ReadAloudPhase.starting ||
              ReadAloudPhase.finalizing => const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator.adaptive(),
              ),
              // With a take made, the next recording replaces
              // it, so the button says redo.
              _ => Icon(lastTakeIndex >= 0 ? Icons.replay : Icons.mic),
            },
            style: IconButton.styleFrom(
              backgroundColor: recording
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary,
              foregroundColor: recording
                  ? theme.colorScheme.onError
                  : theme.colorScheme.onPrimary,
            ).copyWith(side: ring),
          ),
        ),
      ),
    );
    // Discards the recording in progress and begins a fresh one, without
    // spending a take. Its room is kept when hidden, so the mic does not move
    // when recording starts; it fades in and out.
    Widget startOver({required bool iconOnly}) => AnimatedOpacity(
      opacity: recording ? 1.0 : 0.0,
      duration: FluffyThemes.animationDuration,
      child: iconOnly
          ? IconButton(
              tooltip: l10n.readAloudStartOver,
              onPressed: recording ? _recorder.restart : null,
              icon: const Icon(Icons.replay),
            )
          : TextButton.icon(
              onPressed: recording ? _recorder.restart : null,
              icon: const Icon(Icons.replay),
              label: Text(l10n.readAloudStartOver),
            ),
    );

    // Three parts down the panel, each centring its own content: the mic
    // with the tip gets a quarter, and the message and the middle that
    // receives the recording (the live bars and words, then the take) split
    // the rest evenly. No fixed gaps: the
    // parts take their share of whatever height there is, and the message and
    // the recording each scroll on their own when their content outgrows it,
    // as an occasional huge message does (Will, 2026-12-12). The take's slot
    // and the hidden Start over keep their room, so nothing moves as a
    // recording comes in.
    Widget roomy() => Column(
      children: [
        for (final part in [message, takes])
          Expanded(
            flex: 3,
            child: Center(child: SingleChildScrollView(child: part)),
          ),
        Expanded(
          flex: 2,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8.0,
            children: [mic, startOver(iconOnly: false)],
          ),
        ),
      ],
    );
    // A short panel's shares would cut all three. The mic, which never
    // scrolls out of reach, takes the height it needs, with Start over beside
    // it, and the message and the recording scroll above it as one list, with
    // the [tip] between them where it has no room of its own.
    Widget short({Widget? tip}) => Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth,
                  minHeight: constraints.maxHeight,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [message, ?tip, takes],
                ),
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8.0,
          children: [
            // Start over's width, so the mic stays in the middle.
            const SizedBox(width: 48.0),
            mic,
            SizedBox(width: 48.0, child: startOver(iconOnly: true)),
          ],
        ),
      ],
    );
    // Never scaled below 1: the mic and Start over keep their size when the
    // text is made smaller, and the mic's part must hold them.
    final roomyHeight =
        _roomyHeight *
        math.max(
          1.0,
          MediaQuery.textScalerOf(context).factorAt(AppConfig.messageFontSize),
        );
    return LayoutBuilder(
      builder: (context, constraints) =>
          // Too short even with the tip closed, so the tip scrolls with the
          // message rather than taking the message's room.
          constraints.maxHeight < roomyHeight
          ? short(tip: widget.footer)
          : Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxHeight >= roomyHeight
                        ? roomy()
                        : short(),
                  ),
                ),
                // Outside the scrolling area, so the hint is never cut off.
                ?widget.footer,
              ],
            ),
    );
  }
}

/// One player on a read-aloud item, drawn inside a message bubble in that
/// bubble's text colour, with the transcript heard from a take under it.
class _ReadAloudPlayer extends StatelessWidget {
  /// The height of the player row, which the live bars also take.
  static const double playerHeight = 60.0;

  final PangeaAudioFile file;
  final Color color;
  final String eventId;
  final String roomId;
  final bool autoplay;
  final AudioPlaybackSpeedController playbackSpeedController;
  final DosageListeningCategory? listeningCategory;
  final ListeningExposureDeclaration exposure;
  final String? heardTranscript;

  const _ReadAloudPlayer({
    super.key,
    required this.file,
    required this.color,
    required this.eventId,
    required this.roomId,
    required this.autoplay,
    required this.playbackSpeedController,
    required this.exposure,
    this.listeningCategory,
    this.heardTranscript,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final transcript = heardTranscript?.trim() ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // What was heard sits over the player, as a voice message's words
        // sit over its audio in the example message (Will, 2026-12-12).
        if (transcript.isNotEmpty)
          SizedBox(
            width: double.infinity,
            child: Text(
              transcript,
              textAlign: TextAlign.center,
              // Italic, as a voice message's transcript is in chat.
              style: theme.textTheme.titleMedium?.copyWith(
                color: color,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        SizedBox(
          height: playerHeight,
          child: AudioPlayerWidget(
            null,
            color: color,
            linkColor: practiceBubbleLinkColor(context, color),
            fontSize: AppConfig.messageFontSize,
            eventId: eventId,
            roomId: roomId,
            senderId: Matrix.of(context).client.userID!,
            matrixFile: file,
            autoplay: autoplay,
            playbackSpeedController: playbackSpeedController,
            listeningCategory: listeningCategory,
            exposure: exposure,
          ),
        ),
      ],
    );
  }
}

/// Skip and Continue for a read-aloud item, at the foot of the page outside
/// the scrolling content, where the listening exercise keeps its Continue.
/// Skip is always offered: a learner may be somewhere they cannot speak, or
/// the recognizer may not be taking their recording; it records nothing but
/// the usual skip, so the word comes back later. Continue waits for the
/// item to be answered.
class ReadAloudContinueRow extends StatelessWidget {
  final bool complete;
  final VoidCallback onContinue;
  final VoidCallback onSkip;

  const ReadAloudContinueRow({
    super.key,
    required this.complete,
    required this.onContinue,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        spacing: 8.0,
        children: [
          TextButton(onPressed: onSkip, child: Text(l10n.skip)),
          Expanded(
            child: PracticeFocusTarget.continueButton(
              child: PracticeFocusRing(
                builder: (context, ring) => ElevatedButton(
                  style: ButtonStyle(side: ring),
                  onPressed: complete ? onContinue : null,
                  child: Text(
                    l10n.continueText,
                    style: const TextStyle(fontSize: 16.0),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
