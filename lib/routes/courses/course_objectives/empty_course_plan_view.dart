import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// A course plan that loaded with no activities to show. The plan still
/// exists, so unlike a missing one it offers nobody a replacement (#9902).
class EmptyCoursePlanView extends StatelessWidget {
  const EmptyCoursePlanView({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Semantics(
          container: true,
          child: Text(
            L10n.of(context).emptyCoursePlan,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
      ),
    );
  }
}
