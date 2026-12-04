import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';

/// Read-only: who manages the account through one Protected course, and
/// which of its controls are on (managed-accounts.instructions.md, "What the
/// course admin controls"). The student cannot change them, so each switch
/// only shows its state.
class ManagedBySheet extends StatelessWidget {
  final String courseName;

  /// The course's room, when the account still has it; its admins are the
  /// teachers listed.
  final Room? course;
  final ManagingCourse? controls;

  const ManagedBySheet({
    super.key,
    required this.courseName,
    required this.course,
    required this.controls,
  });

  static Future<void> show(
    BuildContext context, {
    required String courseName,
    required Room? course,
    required ManagingCourse? controls,
  }) => showAdaptiveBottomSheet<void>(
    context: context,
    builder: (context) => ManagedBySheet(
      courseName: courseName,
      course: course,
      controls: controls,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final course = this.course;

    List<Widget> group(String title, String group, String courses) {
      final rows = [
        (l10n.messages, ProtectedControls.dms),
        (l10n.calls, ProtectedControls.calls),
        (courses, ProtectedControls.otherCourses),
      ];
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        for (final (label, name) in rows)
          if (controls?.allows(group, name) case final allowed?)
            SwitchListTile.adaptive(
              title: Text(label),
              value: allowed,
              onChanged: null,
            ),
      ];
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(l10n.managedByCourse(courseName)),
        actions: const [CloseButton()],
      ),
      body: ListView(
        children: [
          if (course != null) _Teachers(course: course),
          ...group(
            l10n.protectedInCourse,
            ProtectedControls.inCourse,
            l10n.protectedCourseChatsControl,
          ),
          ...group(
            l10n.protectedOutsideCourse,
            ProtectedControls.outside,
            l10n.protectedOtherCoursesControl,
          ),
        ],
      ),
    );
  }
}

/// The course's teachers, its admins: asked for, since the member list is
/// often not loaded, and read from what is loaded until then.
class _Teachers extends StatefulWidget {
  final Room course;

  const _Teachers({required this.course});

  @override
  State<_Teachers> createState() => _TeachersState();
}

class _TeachersState extends State<_Teachers> {
  late final Future<List<User>> _teachers = _load();

  Future<List<User>> _load() async {
    try {
      return await widget.course.nonBotRoomAdmins;
    } catch (e, s) {
      // The loaded members stand in, and the failure is reported.
      ErrorHandler.logError(e: e, s: s, data: {'room_id': widget.course.id});
      return widget.course.nonBotRoomAdminsLocal;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<User>>(
    future: _teachers,
    builder: (context, snapshot) {
      final teachers = snapshot.data ?? widget.course.nonBotRoomAdminsLocal;
      if (teachers.isEmpty) return const SizedBox.shrink();
      return ListTile(
        leading: const Icon(Icons.school_outlined),
        title: Text(L10n.of(context).yourTeacher),
        subtitle: Text(teachers.map((t) => t.calcDisplayname()).join(', ')),
      );
    },
  );
}
