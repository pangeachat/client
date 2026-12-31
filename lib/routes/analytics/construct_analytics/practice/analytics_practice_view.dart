import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_init_error_indicator.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/completed_analytics_practice_exercises_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/insufficient_data_indicator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/ongoing_analytics_practice_session_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp_tally.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_timer_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/unsubscribed_practice_page.dart';
import 'package:fluffychat/widgets/animated_progress_bar.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';

/// The practice panel: a nav header (close = silent leave, title, feedback
/// flag, explicit End control) with the session's progress bar + wall-clock
/// timer riding at the top of the BODY — session state, not navigation. See
/// routing.instructions.md § Practice is a persistent background session.
class AnalyticsPracticeView extends StatelessWidget {
  final AnalyticsPracticeState controller;

  const AnalyticsPracticeView(this.controller, {super.key});

  Widget _headerActions(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.practiceExerciseState,
    builder: (context, state, _) {
      // A session on its start page is not live yet, so it has nothing to end.
      final hasUnfinishedSession = controller.isLive;

      return ListenableBuilder(
        listenable: controller.notifier,
        builder: (context, _) {
          final exercise = controller.practiceExercise;
          final flagEnabled =
              exercise != null &&
              !controller.notifier.exerciseComplete(exercise);

          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: L10n.of(context).feedbackButton,
                icon: const Icon(Icons.flag_outlined),
                onPressed: flagEnabled
                    ? () => controller.flagExercise(exercise)
                    : null,
              ),
              if (hasUnfinishedSession)
                IconButton(
                  tooltip: L10n.of(context).endPractice,
                  // The same leave affordance as leaving a chat.
                  icon: const Icon(Icons.logout_outlined),
                  onPressed: controller.endSession,
                ),
            ],
          );
        },
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: controller.widget.closeTooltip,
          icon: Icon(controller.widget.closeIcon),
          // Silent leave: the session stays alive in the holder.
          onPressed: controller.widget.close,
        ),
        // A scoped session names its Mission (#9438) or its activity (#10060)
        // under the title,
        // so the learner knows which words the session draws on.
        // The title and its Can-Do are centred.
        centerTitle: true,
        title: ValueListenableBuilder(
          valueListenable: controller.practiceExerciseState,
          builder: (context, _, _) {
            final label = controller.session.session?.scopeLabel;
            final l10n = L10n.of(context);
            final title = Text(
              controller.widget.type == ConstructTypeEnum.morph
                  ? l10n.grammarPractice
                  : l10n.vocabPractice,
            );
            if (label == null) return title;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                title,
                Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          },
        ),
        actions: [_headerActions(context)],
        // The leading slot centres the close button in its 56px, 8px in
        // from the edge; the actions keep the same margin on the right.
        actionsPadding: const EdgeInsets.only(right: 8.0),
      ),
      body: _body(context),
    );
  }

  /// The session's clock, its progress and the XP it has earned so far are
  /// session state, not navigation: they ride at the top of the body, inside
  /// the same width constraints as the page content. The clock sits on the
  /// left and the XP on the right (Will, 2026-12-13).
  Widget _progressAndTimer(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8.0, bottom: 4.0),
    child: Row(
      spacing: 8.0,
      children: [
        ValueListenableBuilder(
          valueListenable: controller.practiceExerciseState,
          builder: (context, state, _) {
            final session = controller.session.session;
            return PracticeTimerWidget(
              key: ValueKey(session?.startedAt ?? DateTime(0)),
              startedAt: session?.startedAt,
              frozenSeconds: session?.state.elapsedSeconds ?? 0,
              onTimeUpdate: controller.session.updateElapsedTime,
              // A session whose first exercise is still generating has no
              // clock yet — it reads a frozen 00:00, the same as the target
              // selection phase before it (#8966).
              isRunning:
                  session?.startedAt != null &&
                  !session!.isComplete &&
                  controller.session.sessionError == null,
            );
          },
        ),
        Expanded(
          child: ValueListenableBuilder(
            valueListenable: controller.progress,
            builder: (context, progress, _) => AnimatedProgressBar(
              height: 20.0,
              widthPercent: progress,
              barColor: Theme.of(context).colorScheme.primary,
              backgroundColor: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest,
            ),
          ),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([
            controller.practiceExerciseState,
            controller.notifier,
          ]),
          builder: (context, _) => PracticeSessionXpTally(
            xp: controller.session.session?.state.answeredXp ?? 0,
          ),
        ),
      ],
    ),
  );

  Widget _body(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8.0),
      child: MaxWidthBody(
        withScrolling: false,
        showBorder: false,
        padding: EdgeInsets.only(left: 32.0, right: 32.0),
        addVerticalPadding: false,
        child: ValueListenableBuilder(
          valueListenable: controller.practiceExerciseState,
          builder: (context, _, _) => Column(
            children: [
              // No progress bar or timer before Start, including while the
              // start page's words are still being picked.
              if (controller.session.session != null &&
                  !controller.awaitingStart)
                _progressAndTimer(context),
              Expanded(child: PracticePanelFocus(child: _content(context))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    const loading = Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator.adaptive(),
      ),
    );
    // Rebuild on every session-flow transition: a load left in flight by
    // a closed panel lands through this notifier, so a reopened panel
    // renders it without this State's setState.
    return ValueListenableBuilder(
      valueListenable: controller.practiceExerciseState,
      builder: (context, _, _) {
        final error = controller.session.sessionError;
        if (error != null) {
          if (error is InsufficientDataException) {
            return InsufficientDataIndicator(
              offline: error.offline,
              ofActivitySession: error.ofActivitySession,
              pausedToday: error.pausedToday,
            );
          }

          return error is UnsubscribedException
              ? const UnsubscribedPracticePage()
              : AnalyticsInitErrorIndicator(
                  reinitialize: controller.startSession,
                );
        }

        final session = controller.session.session;
        if (session != null && controller.awaitingStart) {
          final points = session.plannedPoints;
          return PracticeStartPage(
            type: session.type,
            count: points.length,
            size: session.plannedSize,
            maxSize: session.maxSize,
            maxXp: session.maxXp,
            secondsForBonus: session.secondsForBonus,
            onSizeChanged: controller.setSize,
            onSizeChosen: controller.saveSize,
            emojiWords: session.type == ConstructTypeEnum.vocab
                ? [
                    for (final point in points)
                      point.tokens.first.vocabConstructID,
                  ]
                : const [],
            offline: session.offline,
            scoped: session.isScoped,
            vocabTypes: session.vocabTypes,
            availableVocabTypes: session.availableVocabTypes,
            onVocabTypesChanged: controller.setVocabTypes,
            grammarPoints: session.type == ConstructTypeEnum.morph
                ? session.plannedTargets
                : const [],
            grammarTypes: session.grammarTypes,
            availableGrammarTypes: session.availableGrammarTypes,
            onGrammarTypesChanged: controller.setGrammarTypes,
            onStart: controller.beginSession,
          );
        }
        if (session != null) {
          return session.isComplete && !session.loadFailed
              ? CompletedAnalyticsPracticeExercisesView(
                  session: session,
                  earnedXp: controller.session.earnedXp,
                  // Another round skips the start page: the learner has just
                  // chosen to go again.
                  launchSession: () => controller.startSession(begin: true),
                  levelProgress: controller.levelProgress,
                )
              : OngoingAnalyticsPracticeSessionView(controller);
        }

        return loading;
      },
    );
  }
}
