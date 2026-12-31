import 'package:flutter/material.dart';

import 'package:fluffychat/features/attention_badges/course_number_builder.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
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
    // The same number the rail's course avatar wears: on a phone the courses
    // list is where a learner sees it for every course (#8246). Only
    // room-backed tiles have one; previews and course-plan suggestions skip
    // the watching entirely.
    final space = content.space;
    if (space == null) {
      return AddCourseTile(content: content, onTap: onTap, rovingId: rovingId);
    }

    return CourseNumberBuilder.single(
      course: space,
      builder: (context, number) => AddCourseTile(
        content: content,
        onTap: onTap,
        courseNumber: number,
        rovingId: rovingId,
      ),
    );
  }
}
