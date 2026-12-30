import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/settings/protected_courses/ask_to_graduate_button.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Read-only settings page: who manages the account through one Protected
/// course, and which of its controls are on (managed-accounts.instructions.md,
/// "What the course admin controls"). The student cannot change them, so each
/// switch only shows its state; under them, a managed student can ask to
/// graduate. It draws its own app bar, like the
/// subscription pages (`SettingsPageEnum.managed.addHeader` is false).
class ManagedByPage extends StatefulWidget {
  /// The managing course's room id, from the `managed` settings token.
  final String roomId;
  final Widget closeButton;

  const ManagedByPage({
    super.key,
    required this.roomId,
    required this.closeButton,
  });

  @override
  State<ManagedByPage> createState() => _ManagedByPageState();
}

class _ManagedByPageState extends State<ManagedByPage> {
  final _store = ProtectedCourseStatusStore.instance;
  Future<Map<String, String>>? _names;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// Fresh controls, and the name when the account no longer has the room.
  Future<void> _load() async {
    if (!mounted) return;
    final names = protectedCourseKnownNames(context, [widget.roomId]);
    setState(() {
      _names = names;
    });
    try {
      await _store.refresh(Matrix.of(context).client);
    } catch (e, s) {
      // The page shows what the store already has, and the failure is
      // reported.
      ErrorHandler.logError(e: e, s: s, data: {'room_id': widget.roomId});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final client = Matrix.of(context).client;
    final course = client.getRoomById(widget.roomId);

    List<Widget> group(
      ManagingCourse? controls,
      String title,
      String group,
      String courses,
    ) {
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

    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final status = _store.statusOf(client.userID);
        final controls = status?.courses.firstWhereOrNull(
          (c) => c.roomId == widget.roomId,
        );
        final managed = status?.managedBy.contains(widget.roomId) ?? false;
        return FutureBuilder<Map<String, String>>(
          future: _names,
          builder: (context, snapshot) {
            // Unknown while the preview of a course the student has left is
            // out, and when it fails.
            final knownName =
                snapshot.data?[widget.roomId] ??
                course?.getLocalizedDisplayname();
            final name = knownName ?? l10n.course;
            return Scaffold(
              appBar: AppBar(
                leading: Center(child: widget.closeButton),
                title: Text(managedByLabel(l10n, name)),
                centerTitle: false,
                titleSpacing: 0,
              ),
              body: ListView(
                children: [
                  if (course != null) _Teachers(course: course),
                  ...group(
                    controls,
                    l10n.protectedInCourse,
                    ProtectedControls.inCourse,
                    l10n.protectedCourseChatsControl,
                  ),
                  ...group(
                    controls,
                    l10n.protectedOutsideCourse,
                    ProtectedControls.outside,
                    l10n.protectedOtherCoursesControl,
                  ),
                  // The request has to say which course, so it waits for
                  // the name.
                  if (managed && knownName != null)
                    AskToGraduateButton(courseName: knownName),
                ],
              ),
            );
          },
        );
      },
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
