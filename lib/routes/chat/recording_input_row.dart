import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/editable_transcript.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/transcript_diff_view.dart';
import 'package:fluffychat/routes/chat/recording_cancel_button.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';
import 'package:fluffychat/routes/chat/recording_main_button.dart';
import 'package:fluffychat/routes/chat/recording_press.dart';
import 'package:fluffychat/routes/chat/recording_status.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';

/// Takes the message box's place while a voice message is recorded: the words
/// heard so far, where there are any, above the controls.
class RecordingInputRow extends StatelessWidget {
  final RecordingViewModelState state;

  const RecordingInputRow({required this.state, super.key});

  @override
  Widget build(BuildContext context) {
    final controller = state.controller;
    final editable = controller.editableController;
    final press = state.press;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (editable != null)
          EditableTranscriptDiffField(controller: editable)
        else if (controller.isLive)
          LanguageSemantics(
            langCode: controller.liveLanguage,
            child: _LiveWords(text: controller.liveText),
          ),
        // Above the controls, so that the microphone stays under the finger.
        if (press != null && controller.phase != RecordingPhase.sending)
          _HoldHint(isHold: press.isHold),
        _Controls(state: state, press: press),
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  final RecordingViewModelState state;
  final RecordingPress? press;

  const _Controls({required this.state, required this.press});

  static const double _buttonBoxSize = 48;

  @override
  Widget build(BuildContext context) {
    final controller = state.controller;
    final slide = press?.slide;
    final cancel = controller.phase == RecordingPhase.sending
        ? null
        : state.cancel;
    return Row(
      children: [
        SizedBox.square(
          dimension: _buttonBoxSize,
          child: Center(
            child: slide == null
                ? RecordingCancelButton(onPressed: cancel)
                : ValueListenableBuilder(
                    valueListenable: slide,
                    builder: (context, slide, _) =>
                        RecordingCancelButton(onPressed: cancel, slide: slide),
                  ),
          ),
        ),
        if (controller.canPause) _PauseButton(controller: controller),
        Expanded(child: RecordingStatus(controller: controller)),
        SizedBox.square(
          dimension: _buttonBoxSize,
          child: Center(
            child: RecordingMainButton(
              controller: controller,
              focusNode: state.controlsFocus,
            ),
          ),
        ),
      ],
    );
  }
}

class _PauseButton extends StatelessWidget {
  final RecordingController controller;

  const _PauseButton({required this.controller});

  @override
  Widget build(BuildContext context) {
    final isPaused = controller.phase == RecordingPhase.paused;
    return IconButton(
      tooltip: isPaused ? L10n.of(context).resume : L10n.of(context).pause,
      icon: Icon(
        isPaused
            ? Icons.play_circle_outline_outlined
            : Icons.pause_circle_outline_outlined,
      ),
      onPressed: () =>
          unawaited(isPaused ? controller.resume() : controller.pause()),
    );
  }
}

/// What a hold does next. Waits until the press is a hold, so a tap doesn't
/// flash it.
class _HoldHint extends StatelessWidget {
  final ValueNotifier<bool> isHold;

  const _HoldHint({required this.isHold});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: isHold,
      builder: (context, isHold, hint) => isHold ? hint! : const SizedBox(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Text(
          L10n.of(context).recordingHoldHint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// The words heard so far, replaced in place as the server changes its mind.
/// Keeps to a few lines and shows the newest, so that a long message doesn't
/// push the chat off the screen.
class _LiveWords extends StatelessWidget {
  final ValueNotifier<String> text;

  const _LiveWords({required this.text});

  static const double _maxHeight = 96;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.textScalerOf(context).scale(_maxHeight),
      ),
      child: SingleChildScrollView(
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: ValueListenableBuilder(
          valueListenable: text,
          builder: (context, text, _) => Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Editable transcript surface (D7/D10): the [TextField] renders the settled
/// transcript with the live edit-diff inline (changed words orange, unchanged
/// green — via [EditableTranscriptController.buildTextSpan]); only replaced or
/// deleted source words show struck-through beneath once the buffer diverges.
/// Public so the diff mount is widget-testable without the recording view-model.
class EditableTranscriptDiffField extends StatelessWidget {
  final EditableTranscriptController controller;
  const EditableTranscriptDiffField({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: controller,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              style: theme.textTheme.bodyMedium,
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
              ),
            ),
            if (controller.text != controller.diffBase &&
                controller.diffBase.isNotEmpty)
              ChangedOriginalWords(
                originalAsrText: controller.diffBase,
                currentText: controller.text,
              ),
          ],
        ),
      ),
    );
  }
}
