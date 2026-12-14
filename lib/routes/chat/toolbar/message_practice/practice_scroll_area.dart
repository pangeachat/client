import 'package:flutter/material.dart';

/// The space under the practice bar. An exercise taller than it, which happens
/// on the smallest phones, scrolls with its scrollbar showing, so the learner
/// can see there is more below, as on the call screens (#10024).
class PracticeScrollArea extends StatefulWidget {
  final Widget child;

  const PracticeScrollArea({required this.child, super.key});

  @override
  State<PracticeScrollArea> createState() => _PracticeScrollAreaState();
}

class _PracticeScrollAreaState extends State<PracticeScrollArea> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scrollBehavior = ScrollConfiguration.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => RawScrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        // The theme's grey thumb barely shows on the dark backdrop. A fixed
        // colour stays light in light and dark mode, like the tip's gold.
        thumbColor: Theme.of(context).colorScheme.primaryFixedDim,
        radius: const Radius.circular(3.0),
        crossAxisMargin: 2.0,
        child: ScrollConfiguration(
          // A desktop would otherwise add its own faint scrollbar on top.
          behavior: scrollBehavior.copyWith(scrollbars: false),
          child: SingleChildScrollView(
            controller: _scrollController,
            child: ScrollConfiguration(
              // The message and the answers keep their own scrollbars.
              behavior: scrollBehavior,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
