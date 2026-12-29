import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:async/async.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/segmented_circular_progress.dart';
import 'package:fluffychat/routes/settings/settings_learning/settings_learning.dart';

class StartIGCButton extends StatefulWidget {
  final VoidCallback onPressed;
  final Choreographer choreographer;
  final AssistanceStateEnum initialState;
  final Color initialForegroundColor;

  const StartIGCButton({
    super.key,
    required this.onPressed,
    required this.choreographer,
    required this.initialState,
    required this.initialForegroundColor,
    this.hintOpen,
  });

  /// Whether the goal hint the lightbulb opens and closes is showing, so the
  /// button can say so to a screen reader (#10084).
  final ValueListenable<bool>? hintOpen;

  @override
  State<StartIGCButton> createState() => _StartIGCButtonState();
}

class _StartIGCButtonState extends State<StartIGCButton>
    with TickerProviderStateMixin {
  late final AnimationController _spinController;
  late final Animation<double> _rotation;

  late StreamSubscription _segmentsSubscription;

  late AnimationController _segmentController;

  AssistanceStateEnum? _prevState;
  bool _shouldStop = false;
  bool _didInitSegments = false;

  List<Segment> _prevSegments = [];
  List<Segment> _currentSegments = [];

  final Duration _animationDuration = const Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();

    _spinController =
        AnimationController(vsync: this, duration: _animationDuration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) {
              if (_shouldStop) {
                _spinController.stop();
                _spinController.value = 0;
              } else {
                _spinController.forward(from: 0);
              }
            }
          });

    _rotation = Tween(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _spinController, curve: Curves.linear));

    _segmentController = AnimationController(
      vsync: this,
      duration: _animationDuration,
    );

    final choreographer = widget.choreographer;
    final igc = choreographer.igcController;
    final orchestator = choreographer.orchestratorController;

    _prevState = widget.initialState;

    choreographer.addListener(_handleStateChange);
    igc.activeMatch.addListener(_updateSegments);
    _segmentsSubscription = StreamGroup.merge([
      igc.matchUpdateStream.stream,
      orchestator.suggestionStream.stream,
    ]).listen((_) => _updateSegments());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Initial segments must be computed here, not in initState:
    // _segmentsForState reads Theme.of(context) via stateColor(), which is
    // unavailable until dependencies are ready. Run only once.
    if (_didInitSegments) return;
    _didInitSegments = true;

    _currentSegments = _segmentsForState(
      widget.initialState,
      widget.choreographer.igcController.activeMatch.value,
      overrideColor: widget.initialForegroundColor,
    );
    _prevSegments = List.from(_currentSegments);
    _segmentController.forward(from: 0.0);
  }

  @override
  void dispose() {
    widget.choreographer.removeListener(_handleStateChange);
    widget.choreographer.igcController.activeMatch.removeListener(
      _updateSegments,
    );
    _spinController.dispose();
    _segmentController.dispose();
    _segmentsSubscription.cancel();
    super.dispose();
  }

  void _handleStateChange() {
    final prev = _prevState;
    final current = widget.choreographer.assistanceState;
    _prevState = current;
    if (!mounted || prev == current) return;

    if (current == AssistanceStateEnum.fetching) {
      _shouldStop = false;
      _spinController.forward(from: 0.0);
    } else if (prev == AssistanceStateEnum.fetching) {
      _shouldStop = true;
    }

    _updateSegments();
  }

  void _updateSegments() {
    final activeMatch = widget.choreographer.igcController.activeMatch.value;
    final assistanceState = widget.choreographer.assistanceState;

    final newSegments = _segmentsForState(assistanceState, activeMatch);
    if (_segmentsEqual(newSegments, _currentSegments)) return;

    _prevSegments = List.from(_currentSegments);
    _currentSegments = List.from(newSegments);
    if (mounted) {
      _segmentController.forward(from: 0.0);
    }
  }

  List<Segment> _segmentsForState(
    AssistanceStateEnum state,
    PangeaMatchState? activeMatch, {
    Color? overrideColor,
  }) {
    final theme = Theme.of(context);
    switch (state) {
      case AssistanceStateEnum.noSub:
      case AssistanceStateEnum.noMessage:
      case AssistanceStateEnum.notFetched:
      case AssistanceStateEnum.fetching:
        final segmentPercent = (100 - 5 * 5) / 5; // size of each segment
        return List.generate(5, (_) {
          return Segment(
            segmentPercent,
            overrideColor ?? state.stateColor(context),
          );
        });
      case AssistanceStateEnum.fetched:
      case AssistanceStateEnum.igcComplete:
        final matches = widget.choreographer.igcController.sortedMatches;
        if (matches.isEmpty) {
          return [Segment(100, theme.pangea.successGraphic)];
        }

        final segmentPercent = 100 / matches.length;
        return matches.map((m) {
          final isActiveMatch =
              m.originalMatch.match.offset ==
                  activeMatch?.originalMatch.match.offset &&
              m.originalMatch.match.length ==
                  activeMatch?.originalMatch.match.length;

          final opacity = isActiveMatch
              ? 1.0
              : m.updatedMatch.status.igcButtonOpacity;

          return Segment(
            segmentPercent,
            m.updatedMatch.status.isOpen
                ? (m.updatedMatch.match.isSuggestion
                      ? theme.colorScheme.primary
                      : theme.pangea.errorGraphic)
                : theme.pangea.successGraphic,
            opacity: opacity,
          );
        }).toList();
      case AssistanceStateEnum.suggesting:
      case AssistanceStateEnum.hinting:
        final segmentPercent = (100 - 2 * 5) / 2; // size of each segment
        return List.generate(2, (_) {
          return Segment(segmentPercent, state.stateColor(context));
        });
      case AssistanceStateEnum.suggestionComplete:
        return [Segment(100, theme.pangea.successGraphic)];
      case AssistanceStateEnum.error:
        break;
    }
    return [];
  }

  List<Segment> _getAnimatedSegments(double t) {
    final maxLength = max(_prevSegments.length, _currentSegments.length);

    return List.generate(maxLength, (i) {
      final prev = i < _prevSegments.length
          ? _prevSegments[i]
          : Segment(0, _currentSegments[i].color, opacity: 0);

      final curr = i < _currentSegments.length
          ? _currentSegments[i]
          : Segment(0, _prevSegments[i].color, opacity: 0);

      return Segment(
        lerpDouble(prev.value, curr.value, t)!,
        Color.lerp(prev.color, curr.color, t)!,
        opacity: lerpDouble(prev.opacity, curr.opacity, t)!,
      );
    }).where((s) => s.value > 0).toList();
  }

  bool _segmentsEqual(List<Segment> a, List<Segment> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.choreographer,
        widget.hintOpen,
        // The lightbulb is there only while a hint is: redraw when it clears.
        widget.choreographer.orchestratorController.hint,
      ]),
      builder: (_, _) {
        final assistanceState = widget.choreographer.assistanceState;
        final enableFeedback = assistanceState.allowsFeedback;
        final name = assistanceState.tooltip(context);
        // The ring is an InkWell with no text, so it needs an authored name and
        // role; the tooltip is excluded so the name is not read twice (#8848).
        return Semantics(
          button: true,
          enabled: enableFeedback,
          label: name,
          expanded: assistanceState == AssistanceStateEnum.hinting
              ? widget.hintOpen?.value
              : null,
          child: Tooltip(
            message: name,
            excludeFromSemantics: true,
            child: Material(
              elevation: enableFeedback ? 4.0 : 0.0,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              shadowColor: Theme.of(context).colorScheme.surface.withAlpha(128),
              child: InkWell(
                enableFeedback: enableFeedback,
                customBorder: const CircleBorder(),
                onTap: enableFeedback ? widget.onPressed : null,
                onLongPress: enableFeedback
                    ? () => showDialog(
                        context: context,
                        builder: (c) => const SettingsLearning(),
                        barrierDismissible: false,
                      )
                    : null,
                child: Container(
                  width: 40,
                  height: 40,
                  padding: const EdgeInsets.all(2.0),
                  child: AnimatedBuilder(
                    animation: Listenable.merge([
                      _rotation,
                      _segmentController,
                    ]),
                    builder: (context, _) {
                      final segments = _getAnimatedSegments(
                        _segmentController.value,
                      );
                      return Transform.rotate(
                        angle: _rotation.value * 2 * pi,
                        child: SegmentedCircularProgress(
                          strokeWidth: 3,
                          segments: segments,
                          child: AnimatedOpacity(
                            duration: _animationDuration,
                            opacity: assistanceState.showIcon ? 1.0 : 0.0,
                            child: Icon(
                              size: 18,
                              assistanceState.icon,
                              color: assistanceState.stateColor(context),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
