import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';

/// The bot's words under its face: the line being spoken, growing as its
/// transcript arrives, and the last finished line until the next starts.
/// The height of three lines is always held, so nothing above or below moves
/// when text appears, grows or is hidden; a long line shows its latest three.
class BotCallCaptions extends StatelessWidget {
  final ValueListenable<BotCaption?> caption;
  final bool visible;

  const BotCallCaptions({
    required this.caption,
    required this.visible,
    super.key,
  });

  static const _lines = 3;
  static const _lineHeight = 1.35;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16);
    final style = base.copyWith(color: Colors.white, height: _lineHeight);
    final fontSize = MediaQuery.textScalerOf(
      context,
    ).scale(style.fontSize ?? 16);
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SizedBox(
          height: fontSize * _lineHeight * _lines,
          width: double.infinity,
          child: !visible
              ? null
              : ValueListenableBuilder<BotCaption?>(
                  valueListenable: caption,
                  builder: (context, caption, _) => AnimatedSwitcher(
                    duration: still
                        ? Duration.zero
                        : FluffyThemes.animationDuration,
                    child: caption == null
                        ? const SizedBox.expand()
                        : LayoutBuilder(
                            // A new line fades in; growth inside a line does
                            // not, it just extends. Reversed so a line longer
                            // than the box shows its end; a short one still
                            // sits at the top.
                            key: ValueKey(caption.line),
                            builder: (context, box) => SingleChildScrollView(
                              reverse: true,
                              physics: const NeverScrollableScrollPhysics(),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: box.maxHeight,
                                  minWidth: box.maxWidth,
                                ),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Text(
                                    caption.text,
                                    textAlign: TextAlign.center,
                                    style: style,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
        ),
      ),
    );
  }
}
