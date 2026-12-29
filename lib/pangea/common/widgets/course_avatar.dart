import 'package:flutter/material.dart';

import 'package:badges/badges.dart' as b;

import 'package:fluffychat/features/attention_badges/course_number_badge.dart';
import 'package:fluffychat/features/course_plans/map_clipper.dart';
import 'package:fluffychat/pangea/common/widgets/course_image_builder.dart';
import 'package:fluffychat/widgets/avatar.dart';

class CourseAvatar extends StatelessWidget {
  final Uri? avatar;

  /// The course's quest-plan id, whose cover shows when [avatar] is null. See
  /// [CourseImageBuilder].
  final String? courseId;

  final String displayname;
  final double size;

  /// The course's number, from a `CourseNumberBuilder`: how many things wait
  /// in the course. Zero, and so no badge, where there is no room yet
  /// (add-course previews, course-plan suggestions).
  final int number;

  final Widget? child;

  const CourseAvatar({
    super.key,
    this.avatar,
    this.courseId,
    required this.displayname,
    required this.size,
    this.number = 0,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return CourseNumberBadge(
      number: number,
      position: b.BadgePosition.topEnd(top: -5, end: -7),
      child: ClipPath(
        clipper: MapClipper(),
        child: ExcludeSemantics(
          child: CourseImageBuilder(
            avatar: avatar,
            courseId: courseId,
            builder: (context, image) => Avatar(
              mxContent: image,
              name: displayname,
              border: BorderSide(
                width: 1,
                color: Theme.of(context).dividerColor,
              ),
              borderRadius: BorderRadius.circular(0),
              size: size,
            ),
          ),
        ),
      ),
    );
  }
}
