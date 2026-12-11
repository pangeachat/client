import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// The three add-course steps, in display order, each with its icon. One list
/// keeps the two presentations in lockstep: the full-width buttons
/// ([AddCourseOptions], the Courses panel's empty state) and the compact header
/// icons ([AddCourseHeaderActions], shown once the learner is in a course).
const List<({IconData icon, AddCourseSubpageEnum step})> _addCourseActions = [
  (icon: Icons.auto_stories_outlined, step: AddCourseSubpageEnum.own),
  (icon: Icons.vpn_key_outlined, step: AddCourseSubpageEnum.private),
  (icon: Icons.travel_explore_outlined, step: AddCourseSubpageEnum.browse),
];

String _addCourseLabel(L10n l10n, AddCourseSubpageEnum step) => switch (step) {
  AddCourseSubpageEnum.own => l10n.addCourseStartMyOwn,
  AddCourseSubpageEnum.private => l10n.addCourseEnterCode,
  AddCourseSubpageEnum.browse => l10n.addCourseBrowsePublic,
};

/// Each option is a token-native `setSection` to the `addcourse` left panel at
/// its step (the plan list defaults to the user's target language; no showAll).
void _goToStep(BuildContext context, AddCourseSubpageEnum step) => context.go(
  WorkspaceNav.openAddCoursePage(GoRouterState.of(context).uri, step),
);

/// Builds with whether the add-course actions are hidden for [userId]: a
/// managed student whose teacher has turned off joining other courses is not
/// offered them at all, since the server refuses all three
/// (managed-accounts.instructions.md). Read again whenever `/mine` is, so the
/// actions return when the teacher turns the control on or the student
/// graduates.
///
/// A student who left the managing course stays managed but no longer hears
/// its changes over sync, so [refresh] is called once each time this builder
/// is mounted, unless the last read says no course manages the account:
/// opening the page is what shows them a control turned on or off since.
class AddCourseHiddenBuilder extends StatefulWidget {
  final String? userId;
  final Future<void> Function()? refresh;
  final Widget Function(BuildContext context, bool hidden) builder;

  const AddCourseHiddenBuilder({
    super.key,
    required this.userId,
    required this.builder,
    this.refresh,
  });

  /// Whether the add-course actions are hidden for [userId] as last read.
  static bool hiddenFor(String? userId) =>
      ProtectedCourseStatusStore.instance.statusOf(userId)?.hidesAddCourse ??
      false;

  /// Whether the Courses list itself is hidden for [userId] with
  /// [joinedCourses] courses: while joining other courses is off and the
  /// student has fewer than 3, the list would only repeat their courses, so
  /// the rail and the bar show each course directly instead
  /// (managed-accounts.instructions.md).
  /// Kept while a course invitation waits ([invitePending]): the Courses list
  /// is where an invited course is opened.
  static bool hidesCoursesList(
    String? userId,
    int joinedCourses, {
    bool invitePending = false,
  }) => !invitePending && joinedCourses < 3 && hiddenFor(userId);

  @override
  State<AddCourseHiddenBuilder> createState() => _AddCourseHiddenBuilderState();
}

class _AddCourseHiddenBuilderState extends State<AddCourseHiddenBuilder> {
  @override
  void initState() {
    super.initState();
    final refresh = widget.refresh;
    final managed = ProtectedCourseStatusStore.instance.isManaged(
      widget.userId,
    );
    if (refresh == null || managed == false) return;
    refresh().then<void>(
      (_) {},
      onError: (Object e, StackTrace s) =>
          ErrorHandler.logError(e: e, s: s, data: {}),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ProtectedCourseStatusStore.instance,
    builder: (context, _) => widget.builder(
      context,
      AddCourseHiddenBuilder.hiddenFor(widget.userId),
    ),
  );
}

/// [AddCourseHiddenBuilder.hidesCoursesList] for this client's own courses and
/// invitations.
extension CoursesListClientExtension on Client {
  bool get hidesCoursesList {
    final spaces = rooms.where((r) => r.isSpace);
    return AddCourseHiddenBuilder.hidesCoursesList(
      userID,
      spaces.where((r) => r.membership == Membership.join).length,
      invitePending: spaces.any((r) => r.membership == Membership.invite),
    );
  }
}

/// The three add-course options — Start my own / Enter code for a private
/// course / Browse public courses — as full-width tonal buttons. This is the
/// **empty state** of the Courses panel (shown when the learner is in no
/// courses yet); once they have a course the same three actions ride the panel
/// header as compact icons ([AddCourseHeaderActions]). See
/// routing.instructions.md.
class AddCourseOptions extends StatelessWidget {
  const AddCourseOptions({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, action) in _addCourseActions.indexed) ...[
          if (index > 0) const SizedBox(height: 8.0),
          _HubButton(
            icon: action.icon,
            label: _addCourseLabel(l10n, action.step),
            onTap: () => _goToStep(context, action.step),
          ),
        ],
      ],
    );
  }
}

/// The three add-course actions as compact icon-buttons, for the Courses panel
/// header once the learner has at least one course — so the joined-course list
/// keeps the vertical space three full-width buttons would otherwise take.
class AddCourseHeaderActions extends StatelessWidget {
  const AddCourseHeaderActions({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in _addCourseActions)
          IconButton(
            tooltip: _addCourseLabel(l10n, action.step),
            icon: Icon(action.icon),
            onPressed: () => _goToStep(context, action.step),
          ),
      ],
    );
  }
}

class _HubButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _HubButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: FilledButton.tonalIcon(
        onPressed: onTap,
        icon: Icon(icon, size: 20.0),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
          // Long labels (German, Greek) wrap and fill the button, so without
          // horizontal padding the leading icon sits against the edge (#8299).
          padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 16.0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10.0),
          ),
        ),
      ),
    );
  }
}
