import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_choices_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_content_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_feedback_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_hint_section_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_hints_progress_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_ui_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/audio_analytics_practice_continue_button_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/insufficient_data_indicator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/offline_practice_note.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_exercise_widget.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

class OngoingAnalyticsPracticeSessionView extends StatelessWidget {
  final AnalyticsPracticeState controller;

  const OngoingAnalyticsPracticeSessionView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final isColumnMode = FluffyThemes.isColumnMode(context);
    TextStyle? titleStyle = isColumnMode
        ? Theme.of(context).textTheme.titleLarge
        : Theme.of(context).textTheme.titleMedium;
    titleStyle = titleStyle?.copyWith(fontWeight: FontWeight.bold);

    return ValueListenableBuilder(
      valueListenable: controller.practiceExerciseState,
      builder: (context, state, _) {
        final exercise = controller.practiceExercise;
        final readAloud = switch (state) {
          AsyncLoaded(value: final ReadAloudPracticeExerciseModel loaded) =>
            loaded,
          _ => null,
        };
        return ListenableBuilder(
          listenable: controller.notifier,
          builder: (context, child) => PracticeExerciseFocus(
            exercise: switch (state) {
              AsyncLoaded(value: final loaded) => loaded,
              _ => null,
            },
            isComplete:
                exercise != null &&
                controller.notifier.exerciseComplete(exercise),
            child: child!,
          ),
          child: Column(
            children: [
              Expanded(
                // The prompt, the example and the choices share the panel's
                // height, spread evenly when it has room to spare and
                // scrolling as one list when it does not (Will, 2026-12-11).
                // A read-aloud item fills the panel instead, in three equal
                // parts: message, takes, mic and tip (Will, 2026-12-12).
                child: readAloud != null
                    ? _readAloud(readAloud)
                    : LayoutBuilder(
                        builder: (context, constraints) => SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            child: ListenableBuilder(
                              listenable: controller.notifier,
                              builder: (context, _) {
                                final selectedMorphChoice = controller.notifier
                                    .selectedMorphChoice(exercise);
                                return Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // The feedback flag lives in the practice header
                                        // (AnalyticsPracticeView), right-justified.
                                        const SizedBox(height: 8.0),
                                        const Center(
                                          child: OfflinePracticeNote.session(),
                                        ),
                                        //Hints counter bar for grammar activities only
                                        if (controller.widget.type ==
                                            ConstructTypeEnum.morph)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 16.0,
                                            ),
                                            child:
                                                AnalyticsPracticeExerciseHintsProgress(
                                                  hintsUsed: controller
                                                      .session
                                                      .hintsUsed,
                                                ),
                                          ),
                                        // Listening and speaking have no heading: in
                                        // listening the word is what the learner
                                        // listens for, and speaking practises the whole
                                        // sentence (Will, 2026-12-12).
                                        if (exercise
                                                is! VocabAudioPracticeExerciseModel &&
                                            exercise
                                                is! ReadAloudPracticeExerciseModel)
                                          SizedBox(
                                            height: 75.0,
                                            child: Builder(
                                              builder: (context) {
                                                if (exercise == null) {
                                                  return const SizedBox.shrink();
                                                }

                                                final isAudioExercise =
                                                    exercise.exerciseType ==
                                                    PracticeExerciseTypeEnum
                                                        .lemmaAudio;
                                                final isVocabType =
                                                    controller.widget.type ==
                                                    ConstructTypeEnum.vocab;
                                                // The pronunciation needs the network, so an offline
                                                // session leaves it out.
                                                final showPronunciation =
                                                    isVocabType &&
                                                    !isAudioExercise &&
                                                    controller
                                                            .session
                                                            .session
                                                            ?.offline !=
                                                        true;

                                                final token =
                                                    exercise.tokens.first;

                                                return Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Text(
                                                      isAudioExercise &&
                                                              isVocabType
                                                          ? L10n.of(
                                                              context,
                                                            ).selectAllWords
                                                          : exercise
                                                                .practiceTarget
                                                                .promptText(
                                                                  context,
                                                                ),
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: titleStyle,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                    if (showPronunciation)
                                                      PhoneticTranscriptionWidget(
                                                        exposure: ListeningExposureDeclaration.ofTokens(
                                                          [token],
                                                          langCode: MatrixState
                                                              .pangeaController
                                                              .userController
                                                              .userL2!
                                                              .langCode,
                                                        ),
                                                        text: token
                                                            .vocabConstructID
                                                            .lemma,
                                                        pos: token.pos,
                                                        morph: token.morph.map(
                                                          (k, v) => MapEntry(
                                                            k.name,
                                                            v,
                                                          ),
                                                        ),
                                                        // Analytics practice runs outside any room, so
                                                        // a pronunciation tap here belongs to none.
                                                        roomId: null,
                                                        textLanguage: MatrixState
                                                            .pangeaController
                                                            .userController
                                                            .userL2!,
                                                        style: const TextStyle(
                                                          fontSize: 14.0,
                                                        ),
                                                      ),
                                                  ],
                                                );
                                              },
                                            ),
                                          ),
                                      ],
                                    ),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (exercise != null)
                                          Center(
                                            child: AnalyticsPracticeExerciseContent(
                                              analyticsPracticeExercise:
                                                  exercise,
                                              showHint:
                                                  controller.notifier.showHint,
                                              exampleMessage:
                                                  controller.exampleMessage,
                                              audioFile: controller.data
                                                  .getAudioFile(exercise),
                                              playbackSpeedController: controller
                                                  .audioPlaybackSpeedController,
                                              isComplete: controller.notifier
                                                  .exerciseComplete(exercise),
                                              offline:
                                                  controller
                                                      .session
                                                      .session
                                                      ?.offline ==
                                                  true,
                                              audioTranslation:
                                                  exercise
                                                      is VocabAudioPracticeExerciseModel
                                                  ? controller.data
                                                        .getAudioTranslation(
                                                          exercise,
                                                        )
                                                  : null,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // Directly above the choices it acts on
                                        // (Will, 2026-12-12); listening's sits below.
                                        if (exercise != null &&
                                            exercise
                                                is! VocabAudioPracticeExerciseModel)
                                          AnalyticsPracticeExerciseHintSection(
                                            analyticsPracticeExercise: exercise,
                                            onPressed: controller.onHintPressed,
                                            hintPressed:
                                                controller.notifier.showHint,
                                            enabled: controller.notifier
                                                .enableHintPress(
                                                  exercise,
                                                  controller.session.hintsUsed,
                                                ),
                                          ),
                                        switch (state) {
                                          AsyncError(error: final error) =>
                                            error is InsufficientDataException
                                                ? InsufficientDataIndicator(
                                                    offline: error.offline,
                                                  )
                                                : Column(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      //allow try to reload exercise in case of error
                                                      ErrorIndicator(
                                                        message: error
                                                            .toLocalizedString(
                                                              context,
                                                            ),
                                                      ),
                                                      const SizedBox(
                                                        height: 16,
                                                      ),
                                                      TextButton.icon(
                                                        onPressed: controller
                                                            .startSession,
                                                        icon: const Icon(
                                                          Icons.refresh,
                                                        ),
                                                        label: Text(
                                                          L10n.of(
                                                            context,
                                                          ).tryAgain,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                          AsyncLoaded(value: final exercise) =>
                                            Builder(
                                              builder: (context) {
                                                return PracticeFocusTarget.choices(
                                                  child: AnalyticsPracticeExerciseChoices(
                                                    analyticsPracticeExercise:
                                                        exercise,
                                                    choices: controller.data
                                                        .filteredChoices(
                                                          exercise,
                                                          controller
                                                              .widget
                                                              .type,
                                                        ),
                                                    type:
                                                        controller.widget.type,
                                                    isComplete: controller
                                                        .notifier
                                                        .exerciseComplete(
                                                          exercise,
                                                        ),
                                                    showHint: controller
                                                        .notifier
                                                        .showHint,
                                                    onSelectChoice: controller
                                                        .onSelectChoice,
                                                    selectedChoices: controller
                                                        .notifier
                                                        .selectedChoices,
                                                  ),
                                                );
                                              },
                                            ),
                                          _ => Center(
                                            child: SizedBox(
                                              width: 24,
                                              height: 24,
                                              child:
                                                  CircularProgressIndicator.adaptive(),
                                            ),
                                          ),
                                        },
                                        const SizedBox(height: 16.0),
                                        if (exercise != null &&
                                            selectedMorphChoice != null)
                                          AnalyticsPracticeExerciseFeedback(
                                            analyticsPracticeExercise: exercise,
                                            selectedChoice: selectedMorphChoice,
                                          ),
                                        if (exercise
                                            is VocabAudioPracticeExerciseModel)
                                          AnalyticsPracticeExerciseHintSection(
                                            analyticsPracticeExercise: exercise,
                                            onPressed: controller.onHintPressed,
                                            hintPressed:
                                                controller.notifier.showHint,
                                            enabled: controller.notifier
                                                .enableHintPress(
                                                  exercise,
                                                  controller.session.hintsUsed,
                                                ),
                                          ),
                                        // Per-exercise instructions sit under the
                                        // choices, so the prompt, the example and the
                                        // choices keep their places whether or not a
                                        // tip shows (Will, 2026-12-11).
                                        if (switch (exercise) {
                                              VocabMeaningPracticeExerciseModel() =>
                                                InstructionsEnum.selectMeaning,
                                              VocabEmojiPracticeExerciseModel() =>
                                                InstructionsEnum.selectEmoji,
                                              VocabAudioPracticeExerciseModel() =>
                                                InstructionsEnum
                                                    .selectHeardWords,
                                              _ => null,
                                            }
                                            case final InstructionsEnum tip)
                                          InstructionsInlineTooltip(
                                            instructionsEnum: tip,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 8.0,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ),
              ),
              if (exercise is VocabAudioPracticeExerciseModel)
                ListenableBuilder(
                  listenable: controller.notifier,
                  builder: (context, _) => Container(
                    alignment: Alignment.bottomCenter,
                    child: PracticeFocusTarget.continueButton(
                      child: AudioContinueButton(
                        analyticsPracticeExercise: exercise,
                        onContinue: controller.startNextExercise,
                        exerciseComplete: controller.notifier.exerciseComplete(
                          exercise,
                        ),
                        correctAnswers: controller.notifier
                            .correctAnswersSelected(exercise),
                      ),
                    ),
                  ),
                ),
              if (exercise is ReadAloudPracticeExerciseModel)
                ListenableBuilder(
                  listenable: controller.notifier,
                  builder: (context, _) => PracticeFocusTarget.continueButton(
                    child: ReadAloudContinueRow(
                      complete: controller.notifier.exerciseComplete(exercise),
                      onContinue: controller.startNextExercise,
                      onSkip: () => controller.skipReadAloud(exercise),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _readAloud(ReadAloudPracticeExerciseModel exercise) {
    return ReadAloudExerciseWidget(
      key: ValueKey(exercise.storageKey),
      exercise: exercise,
      referenceAudio: controller.data.getAudioFile(exercise),
      hearItFirst: ToolSetting.hearItFirst.enabled,
      playbackSpeedController: controller.audioPlaybackSpeedController,
      recorderFactory: (reference) => controller.buildReadAloudRecorder(
        reference,
        sentence: exercise.referenceText,
      ),
      onRecorded: (targetHeard, heard) => controller.submitReadAloud(
        exercise,
        targetHeard: targetHeard,
        heard: heard,
      ),
      onMicUnavailable: () => controller.onMicUnavailable(exercise),
      xpAnchorId: AnalyticsPracticeUiController.getChoiceTargetId(
        exercise.heardAnswer,
        controller.widget.type,
      ),
      footer: const InstructionsInlineTooltip(
        instructionsEnum: InstructionsEnum.readAloud,
        padding: EdgeInsets.symmetric(vertical: 8.0),
      ),
    );
  }
}
