import 'package:flutter/material.dart';

import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';

/// Practice when none of its exercises could be loaded: the addled bot, one
/// line (Will, 2026-12-30), and the page's one action at its foot, where the
/// start page keeps Start.
class PracticeLoadFailedView extends StatelessWidget {
  final Object error;
  final VoidCallback onTryAgain;

  const PracticeLoadFailedView({
    required this.error,
    required this.onTryAgain,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth,
                  minHeight: constraints.maxHeight,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400.0),
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ExcludeSemantics(
                            child: BotFace(
                              width: 120.0,
                              expression: BotExpression.addled,
                            ),
                          ),
                          const SizedBox(height: 24.0),
                          // Shown in place, not as a new route, so a screen
                          // reader is told of it (WCAG 4.1.3).
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              rateLimitAwareCopy(
                                context,
                                error,
                                error.toLocalizedString(context),
                              ),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onTryAgain,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56.0),
                textStyle: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                elevation: 3.0,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 28.0),
              label: Text(L10n.of(context).tryAgain),
            ),
          ),
        ),
      ],
    );
  }
}
