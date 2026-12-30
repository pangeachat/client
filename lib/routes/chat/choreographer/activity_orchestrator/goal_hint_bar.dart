import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// The orchestrator's hint on the learner's current goal, as the top strip of
/// the message bar (#10084), where the reply strip also sits: it takes its
/// own room, so the messages move up rather than being covered. It opens by
/// itself when a hint arrives, growing out of the lightbulb's corner, and is
/// put away by its own button or the lightbulb until the next hint.
class GoalHintBar extends StatefulWidget {
  /// Whether the strip is showing; its own button puts it away.
  final ValueNotifier<bool> open;

  /// The hint, empty when there is none.
  final ValueListenable<String> hint;

  const GoalHintBar({required this.open, required this.hint, super.key});

  @override
  State<GoalHintBar> createState() => _GoalHintBarState();
}

class _GoalHintBarState extends State<GoalHintBar>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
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

  ValueNotifier<bool> get _open => widget.open;

  ValueListenable<String> get _hint => widget.hint;

  /// Kept while the strip closes, so it does not empty before it is gone.
  late String _text = _hint.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open.addListener(_onOpen);
    _hint.addListener(_onHint);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _open.removeListener(_onOpen);
    _hint.removeListener(_onHint);
    _curve.dispose();
    _opening.dispose();
    super.dispose();
  }

  void _onOpen() {
    setState(() {
      // What it opens with, since nothing is read while it is put away.
      if (_open.value && _hint.value.isNotEmpty) _text = _hint.value;
    });
    final target = _open.value ? 1.0 : 0.0;
    MediaQuery.disableAnimationsOf(context)
        ? _opening.value = target
        : _opening.animateTo(target);
  }

  void _onHint() {
    // Put away, it keeps the text it closed with: the next goal's hint can
    // arrive while the strip is still closing.
    if (_hint.value.isEmpty || !_open.value) return;
    setState(() => _text = _hint.value);
  }

  // The keyboard opening or closing changes the room the strip may take.
  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  /// The screen's height less the keyboard. Read from the view, because a
  /// scaffold that resizes for the keyboard hides the inset from its body.
  static double _roomAboveKeyboard(BuildContext context) {
    final view = MediaQueryData.fromView(View.of(context));
    return view.size.height - view.viewInsets.bottom;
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
                    // A long hint at large text scrolls inside the strip,
                    // so it never pushes the chat off a short screen.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: _roomAboveKeyboard(context) * 0.3,
                      ),
                      child: SingleChildScrollView(
                        // A live region, so a screen reader says a hint that
                        // opens or changes without the learner looking for it.
                        child: Semantics(
                          liveRegion: true,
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
                                  style: style.copyWith(
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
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
