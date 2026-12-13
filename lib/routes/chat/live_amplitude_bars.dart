import 'package:flutter/material.dart';

/// The bars that rise and fall with the voice while the mic is on: the
/// newest at the right edge, older ones sliding off to the left. Shared by
/// the chat's voice-message recorder and the read-aloud practice item.
///
/// [amplitudes] are 0 to 100, as the recorders keep them (100 + dBFS × 2).
class LiveAmplitudeBars extends StatelessWidget {
  final List<double> amplitudes;
  final Color color;
  final double maxHeight;
  final MainAxisAlignment alignment;

  const LiveAmplitudeBars({
    required this.amplitudes,
    required this.color,
    this.maxHeight = 36.0,
    this.alignment = MainAxisAlignment.end,
    super.key,
  });

  static const double _barWidth = 4.0;
  static const double _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = (constraints.maxWidth / (_barWidth + _gap)).floor();
        final shown = amplitudes.length > count
            ? amplitudes.sublist(amplitudes.length - count)
            : amplitudes;
        return SizedBox(
          height: maxHeight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: alignment,
            children: [
              for (final amplitude in shown)
                Container(
                  margin: const EdgeInsets.only(left: _gap),
                  width: _barWidth,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  height: maxHeight * (amplitude.clamp(0.0, 100.0) / 100),
                ),
            ],
          ),
        );
      },
    );
  }
}
