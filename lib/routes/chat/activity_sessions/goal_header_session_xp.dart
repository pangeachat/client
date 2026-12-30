import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_xp_text.dart';

/// The XP a live session has earned so far (#9559) — its messages, practice
/// credited to its room, and what each goal awarded this session pays — beside
/// the goal header's diamonds. A number, not a meter, so the header keeps
/// its eye on the current goal. Rebuilds as XP lands. Nothing for a viewer
/// who holds no role, or in a session whose language isn't the learner's
/// current one: XP is kept per language, so only its goals would count.
class GoalHeaderSessionXp extends StatelessWidget {
  final Room room;

  const GoalHeaderSessionXp({required this.room, super.key});

  /// Whether [room]'s XP is shown to the learner: they hold a role in it,
  /// and it is in their current language. The burst on an earned goal
  /// follows the same rule, so a session never shows goal XP without its
  /// total.
  static bool shows(Room room) =>
      room.ownRole != null && CourseLanguageScope.sessionInTargetLanguage(room);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: MissionXpCache.instance,
    builder: (context, _) {
      if (!shows(room)) return const SizedBox.shrink();
      final sessionXp = room.client.sessionXp(
        room,
        MissionXpCache.instance.creditedXpByRoom,
      );
      return GoalXpText(L10n.of(context).xpAmount(sessionXp));
    },
  );
}
