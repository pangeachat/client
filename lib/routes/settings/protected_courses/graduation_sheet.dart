import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';

/// What the graduate chose on [GraduationSheet].
sealed class GraduationChoice {
  const GraduationChoice();
}

/// Open the listed course [course], or the listed courses when null.
class FindCourseChoice extends GraduationChoice {
  final PublicCoursesChunk? course;
  const FindCourseChoice(this.course);
}

/// Back to the course they graduated from, whose Can-Do card is their next
/// Can-Do.
class ContinueCourseChoice extends GraduationChoice {
  const ContinueCourseChoice();
}

/// Tells a student they graduated from a Protected course
/// (managed-accounts.instructions.md, Graduation): what they keep, what they
/// can now do, and what to do next, each one tap away. Closed without a
/// choice, it is shown again the next time the app opens.
class GraduationSheet extends StatelessWidget {
  final String courseName;

  /// A listed course in the student's language they are not in, when one was
  /// found.
  final PublicCoursesChunk? listedCourse;

  const GraduationSheet({
    super.key,
    required this.courseName,
    required this.listedCourse,
  });

  static Future<GraduationChoice?> show(
    BuildContext context, {
    required String courseName,
    required PublicCoursesChunk? listedCourse,
  }) => showAdaptiveBottomSheet<GraduationChoice>(
    context: context,
    builder: (context) =>
        GraduationSheet(courseName: courseName, listedCourse: listedCourse),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final listedName = listedCourse?.room.name;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Icon(Icons.school_outlined, size: 48, color: theme.primaryColor),
            Text(
              l10n.graduatedFromCourse(courseName),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(l10n.graduatedYouKeep),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_open_outlined),
              title: Text(l10n.graduatedYouCanNow),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(FindCourseChoice(listedCourse)),
              child: Text(
                listedName != null && listedName.isNotEmpty
                    ? l10n.joinCourseWithTitle(listedName)
                    : l10n.browsePublicCourses,
              ),
            ),
            OutlinedButton(
              onPressed: () =>
                  Navigator.of(context).pop(const ContinueCourseChoice()),
              child: Text(l10n.graduatedNextCanDo(CanDoTerm.singular)),
            ),
          ],
        ),
      ),
    );
  }
}
