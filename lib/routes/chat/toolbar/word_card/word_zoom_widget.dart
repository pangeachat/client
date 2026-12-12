import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/pangea/lemmas/lemma_meaning_builder.dart';
import 'package:fluffychat/routes/analytics/analytics_navigation_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/restore_constructs_mixin.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_builder.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_widget.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/new_word_overlay.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/concealed_answer.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_meaning_display.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_reaction_picker.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/message_unsubscribed_card.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/token_feedback_button.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

class WordZoomWidget extends StatelessWidget {
  final PangeaTokenText token;
  final ConstructIdentifier construct;
  final String langCode;

  final VoidCallback? onClose;
  final Event? event;

  /// POS tag for PT v2 disambiguation (e.g. "VERB").
  final String pos;

  /// Morph features for PT v2 disambiguation (e.g. {"Tense": "Past"}).
  final Map<String, String>? morph;

  final bool enableEmojiSelection;
  final bool enableEmojiReactions;
  final bool enableAnalyticsNavigation;

  /// Whether a blocked construct may be restored from this card's header slot.
  /// False only where the host already offers a restore of its own — the vocab
  /// details page — so the user never sees two restore affordances at once.
  final bool enableRestore;

  final Function(LemmaInfoResponse, PTRequest, PTResponse)? onFlagTokenInfo;
  final ValueNotifier<int>? reloadNotifier;
  final double? maxWidth;

  /// See [LemmaReactionPicker.messenger].
  final ScaffoldMessengerState? messenger;

  /// Hides what would answer a practice item about this word: the meaning
  /// itself is blurred, its lemma and part of speech left readable, and the
  /// emojis are blurred behind a reveal button
  /// ([ConcealedAnswer]), and the card does not open the word's analytics,
  /// which show its meaning.
  final bool concealAnswer;

  /// See [LemmaReactionPicker.answerEmojis]; read only with [concealAnswer].
  final Set<String> answerEmojis;

  const WordZoomWidget({
    super.key,
    required this.token,
    required this.construct,
    required this.langCode,
    required this.pos,
    required this.enableEmojiSelection,
    required this.enableEmojiReactions,
    this.onClose,
    this.event,
    this.morph,
    this.enableAnalyticsNavigation = false,
    this.enableRestore = true,
    this.onFlagTokenInfo,
    this.reloadNotifier,
    this.maxWidth,
    this.messenger,
    this.concealAnswer = false,
    this.answerEmojis = const {},
  });

  Widget _concealed(BuildContext context, {required Widget child}) =>
      concealAnswer
      ? ConcealedAnswer(revealLabel: L10n.of(context).showEmojis, child: child)
      : child;

  void _showNewWordOverlay(BuildContext context) {
    if (TokensUtil.instance.isRecentlyCollected(token)) {
      NewWordOverlay.show(
        context: context,
        target: token.wordCardTargetKey,
        overlayKey: "new-word-${token.uniqueKey}",
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      _showNewWordOverlay(context);
    });

    final language =
        PLanguageStore.byLangCode(langCode) ?? LanguageModel.unknown;

    final Widget content =
        !MatrixState
            .pangeaController
            .subscriptionController
            .showSubscriptionGatedContent
        ? MessageUnsubscribedCard(token: token, onClose: onClose)
        // One fetch each for the meaning and the transcription, shared by
        // every section that reads them — the header's feedback flag, the
        // emoji row, the meaning line, the pronunciation strip — so the card
        // holds both states in one place and can tell whether anything
        // loaded (#8902). The repos already coalesced the sections' duplicate
        // reads; this is about the states being visible together, not the
        // requests.
        : LemmaMeaningBuilder(
            langCode: langCode,
            constructId: construct,
            messageInfo: event?.content ?? {},
            reloadNotifier: reloadNotifier,
            builder: (context, lemma) => PhoneticTranscriptionBuilder(
              textLanguage: language,
              text: token.content,
              reloadNotifier: reloadNotifier,
              builder: (context, transcription) => Container(
                height: AppConfig.scaledToolbarMaxHeight(context) - 8,
                padding: const EdgeInsets.all(12.0),
                constraints: BoxConstraints(
                  maxWidth: maxWidth ?? AppConfig.toolbarMinWidth,
                ),
                child: Column(
                  spacing: 12.0,
                  children: [
                    _WordCardHeader(
                      token: token,
                      langCode: langCode,
                      construct: construct,
                      event: event,
                      onClose: onClose,
                      onFlagTokenInfo: onFlagTokenInfo,
                      enableAnalyticsNavigation:
                          enableAnalyticsNavigation && !concealAnswer,
                      enableRestore: enableRestore,
                      lemma: lemma,
                      transcription: transcription,
                    ),
                    Expanded(
                      child: switch ((lemma.state, transcription.state)) {
                        // Nothing loaded: one indicator for the card rather
                        // than one per section, which read as the same error
                        // twice (#8902). A throttle on either read picks the
                        // "wait a moment" copy, since waiting is then the
                        // remedy; anything else gets the card's own copy.
                        (
                          AsyncError(error: final lemmaError),
                          AsyncError(error: final transcriptionError),
                        ) =>
                          Center(
                            child: ErrorIndicator(
                              message: L10n.of(context).errorFetchingWordInfo,
                              error:
                                  RateLimitPause.isRateLimited(
                                    transcriptionError,
                                  )
                                  ? transcriptionError
                                  : lemmaError,
                              style: const TextStyle(fontSize: 14.0),
                            ),
                          ),
                        _ => Column(
                          spacing: 4.0,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            PhoneticTranscriptionView(
                              controller: transcription,
                              // The card is opened on one construct, so its
                              // pronunciation taps expose the learner to that
                              // lemma rather than to whatever the surface form
                              // parses as.
                              exposure: ListeningExposureDeclaration([
                                construct,
                              ], langCode: langCode),
                              text: token.content,
                              textLanguage: language,
                              pos: pos,
                              morph: morph,
                              // The message this word was tapped in, where the
                              // card was opened from a message at all. The
                              // analytics and style-example hosts pass no
                              // event and are roomless.
                              roomId: event?.room.id,
                              style: const TextStyle(fontSize: 14.0),
                              maxLines: 2,
                            ),
                            _concealed(
                              context,
                              child: LemmaReactionPicker(
                                controller: lemma,
                                constructId: construct,
                                langCode: langCode,
                                event: event,
                                enableSelection: enableEmojiSelection,
                                enableReactions: enableEmojiReactions,
                                form: token.content,
                                messenger: messenger,
                                answerEmojis: concealAnswer
                                    ? answerEmojis
                                    : const {},
                              ),
                            ),
                            LemmaMeaningDisplay(
                              controller: lemma,
                              constructId: construct,
                              concealMeaning: concealAnswer,
                            ),
                          ],
                        ),
                      },
                    ),
                  ],
                ),
              ),
            ),
          );

    return GestureDetector(
      onTap: () {
        // Absorb taps to prevent them from propagating
        // to widgets below and closing the overlay.
      },
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            border: Border.all(
              width: 2,
              color: Theme.of(context).colorScheme.primary,
            ),
            borderRadius: const BorderRadius.all(Radius.circular(25)),
          ),
          height: AppConfig.scaledToolbarMaxHeight(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [content],
          ),
        ),
      ),
    );
  }
}

/// The card's header row: close, the word itself, and a trailing slot.
///
/// Stateful because two of its parts track whether the construct is currently
/// blocked — the trailing slot swaps the feedback flag for a restore button, and
/// the title dims — while [WordZoomWidget] is stateless with no analytics
/// subscription of its own. Without the subscription the card would keep showing
/// Restore after the user tapped it, since blocked state lives in Matrix room
/// state rather than in this widget.
class _WordCardHeader extends StatefulWidget {
  final PangeaTokenText token;
  final String langCode;
  final ConstructIdentifier construct;
  final Event? event;
  final VoidCallback? onClose;
  final Function(LemmaInfoResponse, PTRequest, PTResponse)? onFlagTokenInfo;
  final bool enableAnalyticsNavigation;
  final bool enableRestore;
  final LemmaMeaningBuilderState lemma;
  final PhoneticTranscriptionBuilderState transcription;

  const _WordCardHeader({
    required this.token,
    required this.langCode,
    required this.construct,
    required this.event,
    required this.onClose,
    required this.onFlagTokenInfo,
    required this.enableAnalyticsNavigation,
    required this.enableRestore,
    required this.lemma,
    required this.transcription,
  });

  @override
  State<_WordCardHeader> createState() => _WordCardHeaderState();
}

class _WordCardHeaderState extends State<_WordCardHeader>
    with ConstructRestorer {
  StreamSubscription<AnalyticsStreamUpdate>? _updateSub;
  late bool _blocked;

  @override
  void initState() {
    super.initState();
    _blocked = _readBlocked();
    _updateSub = Matrix.of(context)
        .analyticsDataService
        .updateDispatcher
        .constructUpdateStream
        .stream
        .listen((_) => _refresh());
  }

  @override
  void dispose() {
    _updateSub?.cancel();
    super.dispose();
  }

  bool _readBlocked() => Matrix.of(
    context,
  ).analyticsDataService.isConstructBlocked(widget.construct);

  /// Re-derived from room state rather than read off the update, so a block or
  /// restore of THIS construct from any surface or device lands the same way.
  void _refresh() {
    if (!mounted) return;
    final blocked = _readBlocked();
    if (blocked != _blocked) setState(() => _blocked = blocked);
  }

  @override
  Widget build(BuildContext context) {
    final showRestore = _blocked && widget.enableRestore;

    // The word itself is 28pt text, so the header slot has to grow with the
    // device text size or the word is clipped by its own row
    // (accessibility.instructions.md, Text scaling).
    return SizedBox(
      height: 40.0 * MediaQuery.textScalerOf(context).factorAt(28.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          widget.onClose != null
              ? IconButton(
                  tooltip: L10n.of(context).close,
                  color: Theme.of(context).iconTheme.color,
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                )
              : const SizedBox(width: 40.0, height: 40.0),
          Flexible(
            child: Opacity(
              opacity: _blocked ? 0.5 : 1.0,
              child: LanguageSemantics(
                langCode: widget.langCode,
                child: InkWell(
                  onTap: widget.enableAnalyticsNavigation
                      ? () => AnalyticsNavigationUtil.navigateToAnalytics(
                          context: context,
                          view: ProgressIndicatorEnum.wordsUsed,
                          construct: widget.construct,
                        )
                      : null,
                  borderRadius: BorderRadius.circular(8.0),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40.0),
                    alignment: Alignment.center,
                    child: Text(
                      widget.token.content,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 28.0,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                        color: Theme.of(context).colorScheme.primary,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // The restore button takes the flag's slot rather than adding a
          // fourth control, keeping the header balanced against the close
          // button. Token feedback on a deleted word is the lesser need.
          if (showRestore)
            IconButton(
              tooltip: L10n.of(context).restore,
              color: Theme.of(context).colorScheme.error,
              icon: const Icon(Icons.restore_from_trash_outlined),
              onPressed: () => restoreConstructs(context, [widget.construct]),
            )
          else if (widget.onFlagTokenInfo != null)
            TokenFeedbackButton(
              lemma: widget.lemma,
              transcription: widget.transcription,
              onFlagTokenInfo: widget.onFlagTokenInfo!,
            )
          else
            const SizedBox(width: 40.0, height: 40.0),
        ],
      ),
    );
  }
}
