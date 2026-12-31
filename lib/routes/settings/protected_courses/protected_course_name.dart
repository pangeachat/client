import 'package:flutter/widgets.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Each Protected course's name: the account's own room's, else the room
/// preview's (a course the student has left), else "Course".
Future<Map<String, String>> protectedCourseNames(
  BuildContext context,
  List<String> roomIds,
) async {
  final fallback = L10n.of(context).course;
  final names = await protectedCourseKnownNames(context, roomIds);
  return {for (final roomId in roomIds) roomId: names[roomId] ?? fallback};
}

/// The names that could be read, for where "Course" would not do: a message
/// that has to say which course.
Future<Map<String, String>> protectedCourseKnownNames(
  BuildContext context,
  List<String> roomIds,
) async {
  final Client client = Matrix.of(context).client;
  final names = <String, String>{};
  final missing = <String>[];
  for (final roomId in roomIds) {
    final room = client.getRoomById(roomId);
    if (room == null) {
      missing.add(roomId);
    } else {
      names[roomId] = room.getLocalizedDisplayname();
    }
  }
  if (missing.isNotEmpty) {
    try {
      final summaries = await client.loadRoomSummaries(
        missing,
        l1Code: MatrixState.pangeaController.userController.userL1Code,
      );
      for (final roomId in missing) {
        final name = summaries[roomId]?.displayName;
        if (name != null && name.isNotEmpty) names[roomId] = name;
      }
    } catch (e, s) {
      // The name is left out, for the caller to stand "Course" in or do
      // without, and the failure is reported.
      ErrorHandler.logError(e: e, s: s, data: {'room_ids': missing});
    }
  }
  return names;
}

/// The one place the settings line naming who manages the account is built,
/// so naming the teacher instead of the course is a one-line change.
String managedByLabel(L10n l10n, String courseName) =>
    l10n.managedByCourse(courseName);
