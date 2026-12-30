import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:diacritic/diacritic.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_level_enum.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/widgets/feedback_dialog.dart';
import 'package:fluffychat/pangea/common/widgets/feedback_response_dialog.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/pangea/morphs/morph_features_and_tags.dart';
import 'package:fluffychat/routes/analytics/analytics_subscription_warning.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/analytics_more_menu.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/morph_details_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/vocab_analytics_details_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/morph_analytics_list_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/end_practice_session_dialog.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/vocab_analytics_list_view.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/events/token_info_feedback/show_token_feedback_dialog.dart';
import 'package:fluffychat/routes/chat/events/token_info_feedback/token_info_feedback_request.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class ConstructAnalyticsView extends StatefulWidget {
  final ConstructTypeEnum view;
  final ConstructIdentifier? construct;
  final bool showPracticeButton;
  final Widget closeButton;

  const ConstructAnalyticsView({
    super.key,
    required this.view,
    required this.closeButton,
    this.construct,
    this.showPracticeButton = false,
  });

  @override
  ConstructAnalyticsViewState createState() => ConstructAnalyticsViewState();
}

class ConstructAnalyticsViewState extends State<ConstructAnalyticsView> {
  final TextEditingController searchController = TextEditingController();
  final List<ConstructIdentifier> selectedConstructs = [];

  MorphFeaturesAndTags morphs =
      GrammarConstructsProvider.defaultFeaturesAndTags;

  List<ConstructUses>? vocab;

  /// True until this page's own first read (`_setAnalyticsData`) completes.
  /// `analyticsService.isInitializing` only covers the underlying service sync;
  /// the per-type aggregation runs after that, so without this flag the panel
  /// renders an empty list before the data lands and looks like "no data"
  /// rather than "loading" (#7078). Stays false across later stream-driven
  /// refreshes so they update in place instead of flashing a spinner.
  ///
  /// A single word starts loaded: its detail view reads that one word itself,
  /// so the page has nothing of its own to wait for (#10363).
  late bool loadingAnalytics = _waitsForOwnRead;

  bool get _waitsForOwnRead =>
      widget.construct == null || widget.view == ConstructTypeEnum.morph;

  bool isSearching = false;
  FocusNode searchFocusNode = FocusNode();
  ConstructLevelEnum? selectedConstructLevel;
  StreamSubscription<AnalyticsStreamUpdate>? _constructUpdateSub;
  final ValueNotifier<int> reloadNotifier = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _setAnalyticsData();

    searchController.addListener(() {
      if (mounted) setState(() {});
    });

    _constructUpdateSub = Matrix.of(context)
        .analyticsDataService
        .updateDispatcher
        .constructUpdateStream
        .stream
        .listen(_onConstructUpdate);
  }

  @override
  void didUpdateWidget(covariant ConstructAnalyticsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Each page reads only what it draws, so a state handed another page has
    // not read what that one needs.
    if (oldWidget.view != widget.view ||
        oldWidget.construct != widget.construct) {
      loadingAnalytics = _waitsForOwnRead;
      _setAnalyticsData();
    }
  }

  @override
  void dispose() {
    searchController.dispose();
    _constructUpdateSub?.cancel();
    searchFocusNode.dispose();
    reloadNotifier.dispose();
    super.dispose();
  }

  LanguageModel? get _l2 => MatrixState.pangeaController.userController.userL2;

  Future<void> _setAnalyticsData() async {
    final l2 = _l2;
    if (l2 == null) {
      // The page can still build while sign-out clears the profile, and a
      // signed-out account has no language (CLIENT-FAX). Anything else
      // without one is reported.
      if (Matrix.of(context).client.isLogged()) {
        ErrorHandler.logError(
          e: "No L2 language set for user",
          data: {"view": widget.view, "construct": widget.construct},
          level: SentryLevel.warning,
        );
      }
      if (mounted && loadingAnalytics) {
        setState(() => loadingAnalytics = false);
      }
      return;
    }
    // Each page waits only for what it draws (#10363). A list draws either
    // the vocabulary or the grammar labels, never both. A detail view reads
    // its one construct itself, so reading the whole vocabulary first made
    // every word opened wait for all of them. The grammar detail reads the
    // saved labels synchronously for its titles, so it waits for them to be
    // readable, which is a disk read unless this device has none yet.
    switch (widget.view) {
      case ConstructTypeEnum.morph:
        await _setMorphs();
      case ConstructTypeEnum.vocab:
        if (widget.construct == null) await _setVocab(l2.langCodeShort);
    }
    if (mounted && loadingAnalytics) {
      setState(() => loadingAnalytics = false);
    }
  }

  void _onConstructUpdate(AnalyticsStreamUpdate update) {
    if (update.blockedConstructs != null) {
      _onBlockConstruct(update);
    } else {
      _setAnalyticsData();
    }
  }

  /// Close this construct detail. As a dialog it pops; as the world_v2 right-
  /// column token there is nothing to pop to, so fall back to the analytics
  /// summary for this construct type instead of dead-ending on the loading page
  /// (#7076).
  void _close() => NavigationUtil.popOrGo(
    context,
    WorkspaceNav.closeConstructDetail(
      GoRouterState.of(context).uri,
      widget.view,
    ),
  );

  void _onBlockConstruct(AnalyticsStreamUpdate update) {
    final blocked = update.blockedConstructs;
    if (blocked == null) return;
    vocab?.removeWhere((e) => blocked.contains(e.id));
    if (widget.view == ConstructTypeEnum.vocab) {
      if (widget.construct == null) {
        setState(() {});
      }

      if (blocked.contains(widget.construct)) {
        _close();
      }
    }
  }

  Future<void> _setVocab(String language) async {
    try {
      final analyticsService = Matrix.of(context).analyticsDataService;
      final data = await analyticsService.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        language,
      );

      vocab = data.values.toList();
      vocab!.sort((a, b) {
        final normalizedA = removeDiacritics(a.lemma).toLowerCase();
        final normalizedB = removeDiacritics(b.lemma).toLowerCase();
        return normalizedA.compareTo(normalizedB);
      });
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> _setMorphs() async {
    morphs = await GrammarConstructsProvider.fetchFeaturesAndTags();
    if (mounted) setState(() {});
  }

  Future<Result<void>?> blockConstructs(
    List<ConstructIdentifier> constructs,
  ) async {
    final resp = await showOkCancelAlertDialog(
      context: context,
      title: L10n.of(context).areYouSure,
      message: L10n.of(context).blockLemmaConfirmation,
      isDestructive: true,
    );

    if (resp != OkCancelResult.ok) return null;
    return showFutureLoadingDialog(
      context: context,
      future: () => Matrix.of(
        context,
      ).analyticsDataService.updateService.blockConstructs(constructs),
    );
  }

  Future<void> blockSelectedConstructs() async {
    final res = await blockConstructs(selectedConstructs);
    if (res == null || res.isError) return;
    clearSelectedConstructs();
  }

  void setSelectedConstructLevel(ConstructLevelEnum level) {
    setState(() {
      selectedConstructLevel = selectedConstructLevel == level ? null : level;
    });
  }

  void toggleSearching() {
    setState(() {
      isSearching = !isSearching;
      selectedConstructLevel = null;
      searchController.clear();
    });

    // Search matches cached meanings, which load from disk on first use.
    if (isSearching) {
      LemmaInfoRepo.instance.cacheReady.then((_) {
        if (mounted) setState(() {});
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isSearching) {
        FocusScope.of(context).requestFocus(searchFocusNode);
      } else {
        searchFocusNode.unfocus();
      }
    });
  }

  void toggleSelectedConstruct(ConstructIdentifier construct) {
    setState(() {
      if (selectedConstructs.contains(construct)) {
        selectedConstructs.remove(construct);
      } else {
        selectedConstructs.add(construct);
      }
    });
  }

  void clearSelectedConstructs() {
    setState(() {
      selectedConstructs.clear();
    });
  }

  bool get selectMode => selectedConstructs.isNotEmpty;

  Future<void> onFlagVocabDetails(
    PangeaToken token,
    LemmaInfoResponse lemmaInfo,
    PTRequest ptRequest,
    PTResponse ptResponse,
  ) async {
    final l2 = _l2;
    if (l2 == null) return;
    final requestData = TokenInfoFeedbackRequestData(
      userId: Matrix.of(context).client.userID!,
      detectedLanguage: l2.langCode,
      tokens: [token],
      selectedToken: 0,
      wordCardL1: MatrixState.pangeaController.userController.userL1Code!,
      lemmaInfo: lemmaInfo,
      ptRequest: ptRequest,
      ptResponse: ptResponse,
    );

    await TokenFeedbackUtil.showTokenFeedbackDialog(
      context,
      requestData: requestData,
      langCode: l2.langCode,
      onUpdated: () => reloadNotifier.value++,
    );
  }

  Future<void> onFlagGrammarDetails() async {
    if (widget.view != ConstructTypeEnum.morph) return;

    final construct = widget.construct;
    final feature = construct?.category;
    if (feature == null) return;

    final l10n = L10n.of(context);
    await showDialog(
      context: context,
      builder: (dialogContext) => FeedbackDialog(
        title: l10n.grammarFeedbackDialogTitle,
        onSubmit: (feedback) async {
          Navigator.of(dialogContext).pop();
          final result = await showFutureLoadingDialog(
            context: context,
            future: () => GrammarConstructsProvider.submitTagFeedback(
              feature: feature,
              feedback: feedback,
            ),
          );
          if (!mounted || result.isError) return;
          final response = result.result;
          // Only refresh when the gate actually regenerated the copy; a
          // declined feedback leaves the card untouched (#7676). setState
          // refreshes the synchronously-read titles; the notifier bump makes
          // the async meaning widget re-fetch the merged description.
          if (response?.appliedEdits ?? true) {
            reloadNotifier.value++;
            setState(() {});
          }
          await showDialog(
            context: context,
            builder: (context) => FeedbackResponseDialog(
              title: l10n.grammarFeedbackDialogTitle,
              // The gate's qualitative reply (choreo #2769); static copy
              // only for pre-gate servers that don't send one.
              feedback:
                  response?.userFriendlyResponse ??
                  L10n.of(context).grammarFeedbackSubmittedDesc,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final analyticsService = Matrix.of(context).analyticsDataService;
    final title = widget.construct != null
        ? null
        : switch (widget.view) {
            ConstructTypeEnum.morph => L10n.of(context).grammar,
            ConstructTypeEnum.vocab => L10n.of(context).vocab,
          };

    final showReport =
        widget.view == ConstructTypeEnum.morph && widget.construct != null;

    return Scaffold(
      appBar: AppBar(
        leading: Center(child: widget.closeButton),
        title: title != null
            ? Text(
                title,
                style: FluffyThemes.isColumnMode(context)
                    ? Theme.of(context).textTheme.titleLarge
                    : Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
              )
            : null,
        centerTitle: false,
        titleSpacing: 0,
        actions: [
          if (showReport)
            IconButton(
              color: Theme.of(context).iconTheme.color,
              icon: const Icon(Icons.flag_outlined),
              tooltip: L10n.of(context).reportGrammarIssueTooltip,
              onPressed: onFlagGrammarDetails,
            ),
          // Practice lives top-right in the app bar (not a bottom FAB) so
          // playtesters actually notice it (#7979). Only on the summary
          // (construct == null); a construct detail shows the report flag
          // instead, so the two never collide.
          if (widget.construct == null && widget.showPracticeButton) ...[
            TutorialTarget(
              // Per construct type: the vocabulary and grammar panels are this
              // same widget, and either may be the one open.
              targetId: TutorialTargetIds.analyticsPracticeButton(
                widget.view.name,
              ),
              child: AnalyticsPracticeButton(view: widget.view),
            ),
            const SizedBox(width: 8.0),
          ],
          if (widget.construct == null) AnalyticsMoreMenu(view: widget.view),
        ],
      ),
      body: Padding(
        padding: const EdgeInsetsGeometry.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.construct == null)
              AnalyticsSubscriptionWarning(
                subscription:
                    MatrixState.pangeaController.subscriptionController,
              ),
            Expanded(
              child: analyticsService.isInitializing || loadingAnalytics
                  ? Center(child: CircularProgressIndicator.adaptive())
                  : widget.view == ConstructTypeEnum.morph
                  ? widget.construct == null
                        ? MorphAnalyticsListView(controller: this)
                        : MorphDetailsView(
                            constructId: widget.construct!,
                            reloadNotifier: reloadNotifier,
                          )
                  : widget.construct == null
                  ? VocabAnalyticsListView(controller: this)
                  : VocabDetailsView(
                      constructId: widget.construct!,
                      controller: this,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The Practice pill in the Vocab and Grammar panels' app bar. Until the
/// learner has [minConstructsToPractice] words or grammar points it is locked:
/// it shows a padlock, and a press says why instead of starting a session.
class AnalyticsPracticeButton extends StatelessWidget {
  final ConstructTypeEnum view;
  const AnalyticsPracticeButton({required this.view, super.key});

  static const int minConstructsToPractice = 10;

  /// The label and icon while practice cannot start. The button still answers
  /// a press, so its label is held to the 4.5:1 of any other text (#10336).
  static Color unavailableInk(ColorScheme colorScheme) =>
      colorScheme.onSurfaceVariant;

  /// What sits behind [unavailableInk] while the button is locked.
  static Color lockedFill(ColorScheme colorScheme) =>
      colorScheme.surfaceContainer;

  /// What sits behind [unavailableInk] while analytics are still loading.
  static Color loadingFill(ColorScheme colorScheme) => colorScheme.surface;

  void _showSnackbar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBarAnnounced(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  // world_v2: practice opens as a right-column `practice:<type>` panel that
  // takes over the analytics surface (it is not a route). One session at a
  // time: starting here while the OTHER section holds an unfinished session
  // replaces it, confirming first. (This button is unreachable while THIS
  // section's session is live — its analytics is blocked.) See
  // routing.instructions.md § Practice is a persistent background session.
  Future<void> _startPractice(BuildContext context) async {
    final holder = PracticeSessionHolder.instance;
    if (holder.hasUnfinishedSession && holder.liveType != view) {
      final ended = await EndPracticeSessionDialog.confirmAndEnd(
        context,
        type: holder.liveType!,
      );
      if (!ended) return;
    }

    if (!context.mounted) return;
    context.go(
      WorkspaceNav.openPractice(
        GoRouterState.of(context).uri,
        // Canonical token vocabulary: `grammar`/`vocab`, never the
        // legacy `morph` (ConstructTypeEnum is the one source of truth).
        view,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final analyticsService = Matrix.of(context).analyticsDataService;

    // App-bar-friendly pill (was a bottom FAB, #7979). The enabled colors
    // match the old FAB default — a `primaryContainer` pill — so relocating it
    // to the top-right doesn't change its look.
    //
    // Visible label is the short "Practice" (not "Practice vocabulary" /
    // "Practice grammar"): the panel title already says Vocab/Grammar, so the
    // long phrase was redundant and wide enough to squeeze that title out of
    // the app bar. Keeping the button narrow lets the title stay fully visible
    // (#7979). The full phrase rides along as the tooltip / accessible name.
    final label = L10n.of(context).practice;
    final tooltip = view.practiceButtonText(context);

    // excludeFromSemantics + semanticsLabel: the tooltip otherwise publishes
    // "Practice vocabulary" as a node SEPARATE from the button's own
    // "Practice", splitting the one control's name in two (#8726) — the full
    // phrase belongs ON the button, as the comment above always intended.
    final loading = analyticsService.isInitializing;
    final enabled =
        !loading &&
        analyticsService.numConstructs(view) >= minConstructsToPractice;
    final locked = !loading && !enabled;

    // The padlock and the grey are all a sighted learner gets, so a locked
    // button says "locked" in its name, and why as its hint (#10336).
    final l10n = L10n.of(context);
    final labelText = Text(
      label,
      semanticsLabel: locked ? l10n.lockedItemLabel(tooltip) : tooltip,
    );

    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: FilledButton.icon(
        onPressed: enabled
            ? () => _startPractice(context)
            : () => _showSnackbar(
                context,
                loading ? l10n.loadingPleaseWait : l10n.notEnoughToPractice,
              ),
        icon: Icon(
          locked ? Icons.lock_outline : Symbols.fitness_center,
          size: 18,
        ),
        label: locked
            ? Semantics(hint: l10n.notEnoughToPractice, child: labelText)
            : labelText,
        style: FilledButton.styleFrom(
          backgroundColor: enabled
              ? colorScheme.primary
              : locked
              ? lockedFill(colorScheme)
              : loadingFill(colorScheme),
          foregroundColor: enabled
              ? colorScheme.onPrimary
              : unavailableInk(colorScheme),
        ),
      ),
    );
  }
}
