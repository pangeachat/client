import 'package:flutter/material.dart';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// The three add-course steps, in display order, each with its icon. One list
/// keeps the two presentations in lockstep: the full-width buttons
/// ([AddCourseOptions], the Courses panel's empty state) and the compact header
/// icons ([AddCourseHeaderActions], shown once the learner is in a course).
///
/// The icons are the map variants from the "Add Course Icons" component set in
/// the "Everything outside of Chat" Figma file, exported as 24px SVGs.
const List<({String iconAsset, AddCourseSubpageEnum step})> _addCourseActions =
    [
      (iconAsset: AddCourseIcon.startAsset, step: AddCourseSubpageEnum.own),
      (iconAsset: AddCourseIcon.codeAsset, step: AddCourseSubpageEnum.private),
      (iconAsset: AddCourseIcon.browseAsset, step: AddCourseSubpageEnum.browse),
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
      ProtectedCourseStatusStore.instance.hidesAddCourse(userId);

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
            iconAsset: action.iconAsset,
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
            icon: AddCourseIcon(action.iconAsset),
            onPressed: () => _goToStep(context, action.step),
          ),
      ],
    );
  }
}

/// One of the add-course map icons, drawn like an [Icon]: unless given, its
/// size and colour come from the surrounding [IconTheme], so it matches the
/// header's other icon buttons and the tonal buttons' foreground in either
/// theme.
class AddCourseIcon extends StatelessWidget {
  static const startAsset = 'assets/pangea/add_course/start.svg';
  static const codeAsset = 'assets/pangea/add_course/code.svg';
  static const browseAsset = 'assets/pangea/add_course/browse.svg';

  final String asset;
  final double? size;
  final Color? color;

  const AddCourseIcon(this.asset, {super.key, this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final size = this.size ?? iconTheme.size ?? 24.0;
    final color = this.color ?? iconTheme.color;
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      colorFilter: color == null
          ? null
          : ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

class _HubButton extends StatelessWidget {
  final String iconAsset;
  final String label;
  final VoidCallback onTap;

  const _HubButton({
    required this.iconAsset,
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
        icon: AddCourseIcon(iconAsset, size: 20.0),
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
