import 'package:flutter/material.dart';

import 'package:fluffychat/routes/chat/recording_input_row.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';

/// Shows the message box, or the recording row while there is a recording.
class RecordingComposerSwitch extends StatelessWidget {
  final RecordingViewModelState state;

  /// The message box.
  final Widget child;

  const RecordingComposerSwitch({
    required this.state,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (state.isRecording)
        Focus(
          focusNode: state.rowFocus,
          child: RecordingInputRow(state: state),
        ),
      // Kept, hidden, while the microphone is held: removing the text field
      // would close the phone's keyboard mid-press.
      if (!state.isRecording || state.controller.isHold)
        Offstage(
          key: const ValueKey('composer'),
          offstage: state.isRecording,
          child: child,
        ),
    ],
  );
}
