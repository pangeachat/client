import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';

/// Mounts the writing-assistance ring in the composer only where writing
/// assistance runs: a session played at Medium or Hard has no check to show
/// (`Choreographer.requestWritingAssistance` is the matching check where it is
/// requested). Every other room, and an Easy session, builds the ring as it
/// always has.
class WritingAssistanceRingGate extends StatelessWidget {
  final Room room;
  final WidgetBuilder builder;

  const WritingAssistanceRingGate({
    super.key,
    required this.room,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) => room.playLevel.writingAssistanceOn
      ? builder(context)
      : const SizedBox.shrink();
}
