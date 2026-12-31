import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Rebuilds its row only once [items] have stopped changing for [pause], so
/// dragging the start page's slider or tapping through its tiles changes the
/// emojis once rather than at every step (Will, 2026-12-30).
class PracticeStartSettled<T> extends StatefulWidget {
  final List<T> items;
  final Widget Function(List<T> items) builder;

  const PracticeStartSettled({
    required this.items,
    required this.builder,
    super.key,
  });

  static const Duration pause = Duration(milliseconds: 400);

  @override
  State<PracticeStartSettled<T>> createState() =>
      _PracticeStartSettledState<T>();
}

class _PracticeStartSettledState<T> extends State<PracticeStartSettled<T>> {
  late List<T> _settled = widget.items;
  Timer? _timer;

  @override
  void didUpdateWidget(PracticeStartSettled<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (listEquals(oldWidget.items, widget.items)) return;
    _timer?.cancel();
    if (listEquals(_settled, widget.items)) return;
    _timer = Timer(
      PracticeStartSettled.pause,
      () => setState(() => _settled = widget.items),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_settled);
}
