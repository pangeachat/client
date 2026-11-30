import 'package:flutter/widgets.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A Protected course's name as this account knows it; a course the account
/// has no room for (it left) reads as "Course".
String protectedCourseName(BuildContext context, String roomId) {
  final room = Matrix.of(context).client.getRoomById(roomId);
  return room?.getLocalizedDisplayname() ?? L10n.of(context).course;
}

/// The one place the settings line naming who manages the account is built,
/// so naming the teacher instead of the course is a one-line change.
String managedByLabel(BuildContext context, String roomId) =>
    L10n.of(context).managedByCourse(protectedCourseName(context, roomId));
