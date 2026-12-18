import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat.dart';

/// The orchestrator's hint on the learner's current goal, as the top strip of
/// the message bar (#10084), where the reply strip also sits: it takes its
/// own room, so the messages move up rather than being covered. It opens by
/// itself when a hint arrives, growing out of the lightbulb's corner, and is
/// put away by its own button or the lightbulb until the next hint.
class GoalHintBar extends StatefulWidget {
  final ChatController controller;

  const GoalHintBar(this.controller, {super.key});

  @override
  State<GoalHintBar> createState() => _GoalHintBarState();
}

class _GoalHintBarState extends State<GoalHintBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _opening = AnimationController(
    vsync: this,
    duration: FluffyThemes.animationDuration,
    value: _open.value ? 1.0 : 0.0,
  );

  // No overshoot: the strip only grows, out of the lightbulb's corner.
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _opening,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  ValueNotifier<bool> get _open => widget.controller.goalHintOpen;

  ValueNotifier<String> get _hint =>
      widget.controller.choreographer.orchestratorController.hint;

  /// Kept while the strip closes, so it does not empty before it is gone.
  late String _text = _hint.value;

  @override
  void initState() {
    super.initState();
    _open.addListener(_onOpen);
    _hint.addListener(_onHint);
  }

  @override
  void dispose() {
    _open.removeListener(_onOpen);
    _hint.removeListener(_onHint);
    _curve.dispose();
    _opening.dispose();
    super.dispose();
  }

  void _onOpen() {
    setState(() {});
    final target = _open.value ? 1.0 : 0.0;
    MediaQuery.disableAnimationsOf(context)
        ? _opening.value = target
        : _opening.animateTo(target);
  }

  void _onHint() {
    if (_hint.value.isEmpty) return;
    setState(() => _text = _hint.value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final style = theme.textTheme.bodyLarge ?? const TextStyle();
    // Put away, the strip has no height but is still mounted: keep its
    // button out of the tab order and off the screen reader.
    final open = _open.value;
    return SizeTransition(
      sizeFactor: _curve,
      alignment: Alignment.bottomCenter,
      child: ExcludeFocus(
        excluding: !open,
        child: ExcludeSemantics(
          excluding: !open,
          child: ScaleTransition(
            scale: _curve,
            alignment: AlignmentDirectional.bottomEnd.resolve(
              Directionality.of(context),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 16.0,
                      top: 6.0,
                      bottom: 2.0,
                    ),
                    child: Text.rich(
                      key: const ValueKey('goal-hint-text'),
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${l10n.goalHint}: ',
                            style: style.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          TextSpan(
                            text: _text,
                            style: style.copyWith(fontStyle: FontStyle.italic),
                          ),
                        ],
                      ),
                      // A hint is one short sentence; a long one must not take
                      // the screen from the chat.
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.close,
                  icon: const Icon(Icons.close, size: 20.0),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _open.value = false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
