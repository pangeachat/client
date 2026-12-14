import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/course_access/course_access.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';

/// The "Who can join?" picker, the one place the kinds of course are
/// described — joining-courses.instructions.md § Course access. It lists the
/// four kinds in the educator dashboard's order; Protected is set only from
/// the dashboard, so it is never picked here.
class CourseAccessSheet extends StatefulWidget {
  final CourseAccess? initialAccess;

  /// Whether the course is Protected: Protected shows as its kind and the
  /// other kinds are locked, because only the dashboard changes it.
  final bool isProtected;

  const CourseAccessSheet({
    super.key,
    required this.initialAccess,
    this.isProtected = false,
  });

  /// Resolves to the setting chosen with Done, or null when dismissed or when
  /// the course is Protected.
  static Future<CourseAccess?> show(
    BuildContext context,
    CourseAccess? initialAccess, {
    bool isProtected = false,
  }) => showAdaptiveBottomSheet<CourseAccess>(
    context: context,
    builder: (context) => CourseAccessSheet(
      initialAccess: initialAccess,
      isProtected: isProtected,
    ),
  );

  @override
  State<CourseAccessSheet> createState() => _CourseAccessSheetState();
}

class _CourseAccessSheetState extends State<CourseAccessSheet> {
  late CourseAccess? _selected = widget.initialAccess;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final isProtected = widget.isProtected;
    // A Protected course has Private's settings, but its kind is Protected.
    final selected = isProtected ? null : _selected;

    // Done stays in view under the options, which scroll when their
    // descriptions are taller than the sheet.
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16.0,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8.0,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.whoCanJoin,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (isProtected) Text(l10n.courseKindProtectedLocked),
                    RadioGroup<CourseAccess>(
                      groupValue: selected,
                      onChanged: (access) => setState(() => _selected = access),
                      child: Column(
                        spacing: 8.0,
                        children: [
                          for (final access in CourseAccess.values)
                            RadioListTile<CourseAccess>(
                              value: access,
                              enabled: !isProtected,
                              controlAffinity: ListTileControlAffinity.trailing,
                              secondary: CircleAvatar(
                                backgroundColor:
                                    theme.colorScheme.secondaryContainer,
                                foregroundColor:
                                    theme.colorScheme.onSecondaryContainer,
                                child: Icon(access.icon),
                              ),
                              title: Text(
                                access.label(l10n),
                                style: theme.textTheme.titleMedium,
                              ),
                              subtitle: Text(access.description(l10n)),
                              tileColor: access == selected
                                  ? theme.colorScheme.primaryFixedDim.withAlpha(
                                      50,
                                    )
                                  : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppConfig.borderRadius / 2,
                                ),
                                side: BorderSide(
                                  width: 2.0,
                                  color: access == selected
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.outlineVariant,
                                ),
                              ),
                            ),
                          // Protected is set on the educator dashboard, never
                          // here. It has Private's listing and join rule, so it
                          // is not a CourseAccess value. It is enabled only to
                          // read as the current kind, and has no tap.
                          ListTile(
                            enabled: isProtected,
                            selected: isProtected,
                            leading: CircleAvatar(
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                              foregroundColor:
                                  theme.colorScheme.onSurfaceVariant,
                              child: const Icon(Icons.shield_outlined),
                            ),
                            title: Text(
                              l10n.courseAccessProtected,
                              style: theme.textTheme.titleMedium,
                            ),
                            subtitle: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l10n.courseKindProtectedDesc),
                                if (!isProtected)
                                  Text(l10n.courseKindProtectedHow),
                              ],
                            ),
                            tileColor: isProtected
                                ? theme.colorScheme.primaryFixedDim.withAlpha(
                                    50,
                                  )
                                : null,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppConfig.borderRadius / 2,
                              ),
                              side: BorderSide(
                                width: 2.0,
                                color: isProtected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outlineVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      l10n.courseAccessCodeNote,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            FilledButton(
              onPressed: isProtected
                  ? () => Navigator.of(context).pop()
                  : selected == null
                  ? null
                  : () => Navigator.of(context).pop(selected),
              child: Text(l10n.done),
            ),
          ],
        ),
      ),
    );
  }
}
