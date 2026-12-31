import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/pressable_button.dart';

class InstructionsInlineTooltip extends StatelessWidget {
  final InstructionsEnum instructionsEnum;
  final bool animate;
  final EdgeInsets? padding;
  final TextStyle? textStyle;
  final Widget? extraContent;

  const InstructionsInlineTooltip({
    super.key,
    required this.instructionsEnum,
    this.animate = true,
    this.padding,
    this.textStyle,
    this.extraContent,
  });

  @override
  Widget build(BuildContext context) {
    return InlineTooltip(
      message: instructionsEnum.body(L10n.of(context)),
      isClosed: instructionsEnum.isToggledOff,
      onClose: () => instructionsEnum.setToggledOff(true),
      animate: animate,
      padding: padding,
      textStyle: textStyle,
      extraContent: extraContent,
    );
  }
}

class InlineTooltip extends StatefulWidget {
  final String message;
  final List<InlineSpan>? richText;
  final bool isClosed;

  final EdgeInsets? padding;
  final VoidCallback? onClose;
  final bool animate;

  final TextStyle? textStyle;
  final Widget? extraContent;
  final Color? backgroundColor;
  final IconData? icon;

  /// Whether the tooltip has an X. A note that is part of a room's record has
  /// none.
  final bool closable;

  const InlineTooltip({
    super.key,
    required this.message,
    required this.isClosed,
    this.richText,
    this.onClose,
    this.animate = true,
    this.padding,
    this.textStyle,
    this.extraContent,
    this.backgroundColor,
    this.icon,
    this.closable = true,
  });

  @override
  InlineTooltipState createState() => InlineTooltipState();
}

class InlineTooltipState extends State<InlineTooltip>
    with TickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _animation;

  bool _isClosed = true;

  @override
  void initState() {
    super.initState();
    _isClosed = widget.isClosed;
    _openTooltip();
  }

  @override
  void didUpdateWidget(covariant InlineTooltip oldWidget) {
    if (oldWidget.message != widget.message) {
      _isClosed = widget.isClosed;
      _openTooltip();
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _openTooltip() async {
    if (widget.animate) {
      _controller?.dispose();
      _controller = AnimationController(
        duration: FluffyThemes.animationDuration,
        vsync: this,
      );

      _animation = CurvedAnimation(
        parent: _controller!,
        curve: Curves.easeInOut,
      );

      // Start in correct state
      if (!_isClosed) {
        await _controller!.forward();
      }
    }

    if (mounted) setState(() {});
  }

  Future<void> _closeTooltip() async {
    widget.onClose?.call();
    setState(() => _isClosed = true);

    if (widget.animate) {
      await _controller?.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: widget.padding ?? const EdgeInsets.all(0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Raised like the message toolbar's buttons, and pressed to close
          // where it can be closed (Will, 2026-12-12).
          PressableButton(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius),
            color: Theme.of(context).pangea.goldFixed,
            colorFactor: 0.3,
            focusable: false,
            onPressed: widget.closable ? _closeTooltip : null,
            builder: (context, depressed, shadowColor) => DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppConfig.borderRadius),
                // The paler fixed gold: the bright fill read as low contrast
                // under its dark ink (Will, 2026-12-12).
                color:
                    widget.backgroundColor ??
                    Theme.of(context).pangea.goldFixed,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6.0),
                      child: Icon(
                        widget.icon ?? Icons.lightbulb,
                        size: 20,
                        color: Theme.of(context).pangea.onGoldFixed,
                      ),
                    ),
                    Flexible(
                      child: Center(
                        child: Semantics(
                          container: true,
                          child: widget.richText != null
                              ? RichText(
                                  textScaler: MediaQuery.textScalerOf(context),
                                  text: TextSpan(
                                    children: widget.richText,
                                    style:
                                        widget.textStyle ??
                                        (FluffyThemes.isColumnMode(context)
                                                ? Theme.of(
                                                    context,
                                                  ).textTheme.titleSmall
                                                : Theme.of(
                                                    context,
                                                  ).textTheme.bodyMedium)
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).pangea.onGoldFixed,
                                            ),
                                  ),
                                  textAlign: TextAlign.center,
                                )
                              : Text(
                                  widget.message,
                                  style:
                                      widget.textStyle ??
                                      (FluffyThemes.isColumnMode(context)
                                              ? Theme.of(
                                                  context,
                                                ).textTheme.titleSmall
                                              : Theme.of(
                                                  context,
                                                ).textTheme.bodyMedium)
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).pangea.onGoldFixed,
                                          ),
                                  textAlign: TextAlign.center,
                                ),
                        ),
                      ),
                    ),
                    if (widget.closable) ...[
                      const SizedBox(width: 4.0),
                      IconButton(
                        tooltip: L10n.of(context).closeHint,
                        // Even padding, so the focus ring circles the X instead
                        // of hugging it off-centre.
                        padding: const EdgeInsets.all(2.0),
                        constraints: const BoxConstraints(),
                        // Material's focus wash all but vanishes on the gold fill
                        // (#9278), so the X wears the shared ring in the fill's
                        // own ink.
                        style: ButtonStyle(
                          side: FocusRingTapTarget.ringSideProperty(
                            context,
                            color: Theme.of(context).pangea.onGoldFixed,
                          ),
                        ),
                        icon: Icon(
                          Icons.close_outlined,
                          size: 20,
                          color: Theme.of(context).pangea.onGoldFixed,
                        ),
                        onPressed: _closeTooltip,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (widget.extraContent != null) ...[
            const SizedBox(height: 8),
            widget.extraContent!,
          ],
        ],
      ),
    );

    return widget.animate
        ? SizeTransition(
            sizeFactor: _animation!,
            alignment: AlignmentDirectional.topStart,
            // Closed, it stays in the tree with no height, where its X must
            // not keep focus or be a stop that shows nothing.
            child: ExcludeFocus(excluding: _isClosed, child: content),
          )
        : (_isClosed ? const SizedBox.shrink() : content);
  }
}
