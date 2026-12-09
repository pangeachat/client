import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/subscription/widgets/frame_container.dart';
import 'package:fluffychat/l10n/l10n.dart';

class UserSubscriptionPlanCard extends StatelessWidget {
  final String subscriptionTitle;
  final String? paymentPeriodDescription;
  final String? priceDisplay;

  /// The full price, struck through beside [priceDisplay] when a discount
  /// lowers the next payment.
  final String? struckPriceDisplay;

  /// Shows [paymentPeriodDescription] as an error, for a failed renewal.
  final bool paymentPeriodIsError;

  /// The manage button's label; "Change" when null. "Add a card" when no card
  /// is on file, since the same Stripe page adds one.
  final String? manageLabel;

  final bool showCancel;
  final ValueNotifier<bool>? canCancelNotifier;
  final VoidCallback? onCancel;

  final bool showManage;
  final ValueNotifier<bool>? canManageNotifier;
  final VoidCallback? onManage;

  const UserSubscriptionPlanCard({
    super.key,
    required this.subscriptionTitle,
    this.paymentPeriodDescription,
    this.priceDisplay,
    this.struckPriceDisplay,
    this.paymentPeriodIsError = false,
    this.manageLabel,
    this.showCancel = false,
    this.canCancelNotifier,
    this.onCancel,
    this.showManage = false,
    this.canManageNotifier,
    this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);

    final priceDisplay = this.priceDisplay;
    final struckPriceDisplay = this.struckPriceDisplay;
    final paymentPeriodDescription = this.paymentPeriodDescription;
    final priceStyle =
        (isColumnMode
                ? theme.textTheme.titleMedium
                : theme.textTheme.titleSmall)
            ?.copyWith(fontWeight: FontWeight.bold);

    final buttonStyle = ElevatedButton.styleFrom(
      backgroundColor: theme.colorScheme.surface,
      foregroundColor: theme.colorScheme.onSurface,
      shape: RoundedRectangleBorder(
        side: BorderSide(width: 1, color: theme.colorScheme.onSurface),
        borderRadius: BorderRadius.circular(100),
      ),
      padding: EdgeInsets.symmetric(vertical: 0.0, horizontal: 12.0),
    );

    return FrameContainer(
      title: L10n.of(context).yourPlan,
      titleStyle:
          (isColumnMode
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.titleMedium)
              ?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onPrimaryContainer,
              ),
      titlePadding: isColumnMode
          ? const EdgeInsets.all(12.0)
          : const EdgeInsets.all(4.0),
      padding: EdgeInsets.all(8.0),
      frameColor: theme.colorScheme.primaryContainer,
      outlineColor: theme.colorScheme.surface,
      backgroundColor: theme.colorScheme.surface,
      foregroundColor: theme.colorScheme.onPrimaryContainer,
      borderRadius: 12.0,
      child: Column(
        spacing: 12.0,
        children: [
          Column(
            spacing: 8.0,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      subscriptionTitle,
                      style: isColumnMode
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleSmall,
                    ),
                  ),
                  if (priceDisplay != null)
                    Text(priceDisplay, style: priceStyle),
                  if (priceDisplay != null && struckPriceDisplay != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: Text(
                        struckPriceDisplay,
                        semanticsLabel: L10n.of(
                          context,
                        ).fullPriceStruck(struckPriceDisplay),
                        style: priceStyle?.copyWith(
                          fontWeight: FontWeight.normal,
                          color: theme.disabledColor,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                ],
              ),
              if (paymentPeriodDescription != null)
                Text(
                  paymentPeriodDescription,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: paymentPeriodIsError
                        ? theme.colorScheme.error
                        : theme.disabledColor,
                  ),
                ),
            ],
          ),
          if (showManage || showCancel)
            Row(
              spacing: 12.0,
              children: [
                if (showManage)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final content = Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              manageLabel ?? L10n.of(context).change,
                              style: isColumnMode
                                  ? theme.textTheme.titleMedium
                                  : theme.textTheme.titleSmall,
                            ),
                          ],
                        );

                        final canManageNotifier = this.canManageNotifier;
                        if (canManageNotifier != null) {
                          return ValueListenableBuilder(
                            valueListenable: canManageNotifier,
                            builder: (context, canManage, _) => ElevatedButton(
                              onPressed: canManage ? onManage : null,
                              style: buttonStyle,
                              child: content,
                            ),
                          );
                        }

                        return ElevatedButton(
                          onPressed: null,
                          style: buttonStyle,
                          child: content,
                        );
                      },
                    ),
                  ),
                if (showCancel)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final content = Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              L10n.of(context).cancel,
                              style: isColumnMode
                                  ? theme.textTheme.titleMedium
                                  : theme.textTheme.titleSmall,
                            ),
                          ],
                        );

                        final canCancelNotifier = this.canCancelNotifier;
                        if (canCancelNotifier != null) {
                          return ValueListenableBuilder(
                            valueListenable: canCancelNotifier,
                            builder: (context, canCancel, _) => ElevatedButton(
                              onPressed: canCancel ? onCancel : null,
                              style: buttonStyle,
                              child: content,
                            ),
                          );
                        }

                        return ElevatedButton(
                          onPressed: null,
                          style: buttonStyle,
                          child: content,
                        );
                      },
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
