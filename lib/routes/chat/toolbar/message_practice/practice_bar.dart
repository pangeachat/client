import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';

/// The bar across the top of message practice: the way out at the leading
/// edge, where every panel keeps its close, and how far the learner has got.
/// A close on the dark backdrop beside the practice types was hard to find
/// (#10024).
class PracticeBar extends StatelessWidget {
  final PracticeController controller;
  final VoidCallback onClose;

  const PracticeBar(this.controller, {required this.onClose, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Opaque, so on web with the semantics tree on a click on the bar's
    // background stays on the bar instead of reaching the backdrop, which
    // would close practice.
    return Semantics(
      container: true,
      hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
      child: AppBar(
        primary: false,
        automaticallyImplyLeading: false,
        toolbarHeight: FluffyThemes.isShortScreen(context)
            ? kToolbarHeight
            : null,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: L10n.of(context).closePractice,
          onPressed: onClose,
        ),
        title: Text(L10n.of(context).practice),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0),
        actions: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final totalSteps = controller.totalSteps;
              if (totalSteps == 0) return const SizedBox.shrink();
              return Text(
                L10n.of(
                  context,
                ).practiceStepProgress(controller.completedSteps, totalSteps),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
