import 'package:flutter/material.dart';

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';

/// The single forward CTA at the bottom of an onboarding step.
///
/// Filled with the `primary` colour — matching the activity start page's
/// primary CTA — so it can't be confused with the tonal `secondaryContainer`
/// selection options above it (#8639).
///
/// [error] is the failure of the last press, shown above the button so the
/// person knows to press it again. Steps that show their failures elsewhere
/// leave it null.
class OnboardingForwardButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;
  final bool loading;
  final Object? error;

  const OnboardingForwardButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.loading = false,
    this.error,
  });

  static const Duration _fade = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = this.error;
    return Column(
      spacing: 12.0,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (error != null)
          ErrorIndicator(
            // Offline, the failure itself says little; tell the person what
            // to do instead (onboarding.instructions.md § What onboarding
            // reads and saves).
            message:
                ConnectionStatusController.instance.status.value ==
                    ConnectionStatus.offline
                ? L10n.of(context).onboardingOfflineError
                : error.toLocalizedString(context),
            error: error,
          ),
        ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: theme.colorScheme.primary,
            foregroundColor: theme.colorScheme.onPrimary,
            minimumSize: const Size.fromHeight(48),
          ),
          // Sized by its label, so it grows with large text and holds a label
          // that wraps; the label keeps its place, faded out, while the
          // progress bar shows, so the button keeps its height
          // (accessibility.instructions.md § Text scaling).
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedOpacity(
                opacity: loading ? 0.0 : 1.0,
                duration: _fade,
                child: Text(label, textAlign: TextAlign.center),
              ),
              AnimatedSwitcher(
                duration: _fade,
                child: loading
                    ? SizedBox(
                        key: const ValueKey('loading'),
                        width: double.infinity,
                        child: LinearProgressIndicator(
                          color: theme.colorScheme.onPrimary,
                          backgroundColor: theme.colorScheme.onPrimary
                              .withValues(alpha: 0.24),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
