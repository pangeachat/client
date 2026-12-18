import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

/// The microphone in the message box. A finger or a mouse starts recording as
/// it goes down; a keyboard or a screen reader starts it with one press.
class RecordingMicButton extends StatelessWidget {
  final FocusNode focusNode;
  final ValueChanged<PointerDownEvent> onPointerDown;
  final VoidCallback onPressed;

  const RecordingMicButton({
    required this.focusNode,
    required this.onPointerDown,
    required this.onPressed,
    super.key,
  });

  static bool _isMainButton(int buttons) => buttons == kPrimaryButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Listener(
      onPointerDown: (event) {
        if (_isMainButton(event.buttons)) onPointerDown(event);
      },
      // Takes the press from the button and its tooltip, which would otherwise
      // act on it too.
      child: RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                () =>
                    EagerGestureRecognizer(allowedButtonsFilter: _isMainButton),
                (_) {},
              ),
        },
        child: IconButton(
          focusNode: focusNode,
          tooltip: L10n.of(context).voiceMessageHoldOrTap,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            backgroundColor: theme.bubbleColor,
            foregroundColor: theme.onBubbleColor,
          ).copyWith(side: FocusRingTapTarget.ringSideProperty(context)),
          icon: const Icon(Icons.mic_none_outlined),
        ),
      ),
    );
  }
}
