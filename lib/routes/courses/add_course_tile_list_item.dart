import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/spaces/knocking_users_builder.dart';
import 'package:fluffychat/routes/courses/add_course_tile.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';

/// One course in a list of add-course tiles, inside a [RovingFocusGroup] that
/// lists [rovingId].
class AddCourseTileListItem extends StatelessWidget {
  final AddCourseTileContent content;
  final VoidCallback onTap;
  final String rovingId;

  const AddCourseTileListItem({
    super.key,
    required this.content,
    required this.onTap,
    required this.rovingId,
  });

  @override
  Widget build(BuildContext context) {
    // Mobile has no nav rail, so the courses list is where an admin sees
    // that someone is knocking — the same red "!" the rail's course avatar
    // wears (#8246). Only room-backed tiles can have a knock; previews and
    // course-plan suggestions skip the member request entirely.
    final space = content.space;
    if (space == null) {
      return AddCourseTile(content: content, onTap: onTap, rovingId: rovingId);
    }

    return KnockingUsersBuilder(
      room: space,
      builder: (context, knockingUsers) => AddCourseTile(
        content: content,
        onTap: onTap,
        hasKnockingUsers: knockingUsers.isNotEmpty,
        rovingId: rovingId,
      ),
    );
  }
}
