import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/subscription/subscription_constants.dart';

/// The star art behind the subscription pages and the free trial page
/// (subscriptions.instructions.md § Star background). List it first in the
/// page's [Stack], so the cards sit over it.
///
/// The on-screen keyboard shortens a page, and art that only filled the page
/// would shrink with it (#10145). This art keeps the height the page has
/// without a keyboard, so the stars hold still and the keyboard covers them.
class StarBackground extends StatelessWidget {
  const StarBackground({super.key});

  /// How much the keyboard has shortened the page: what it covers beyond the
  /// home indicator's strip, which the page never reaches into. Read from the
  /// window, as a [Scaffold] hides the keyboard from the body it resizes.
  static double _heightBehindKeyboard(BuildContext context) {
    final view = View.of(context);
    return math.max(0, view.viewInsets.bottom - view.viewPadding.bottom) /
        view.devicePixelRatio;
  }

  @override
  Widget build(BuildContext context) {
    // The builder runs again each time the keyboard changes the page's height.
    return LayoutBuilder(
      builder: (context, _) => Stack(
        children: [
          Positioned.fill(
            bottom: -_heightBehindKeyboard(context),
            child: ExcludeSemantics(
              child: CachedNetworkImage(
                imageUrl:
                    '${AppConfig.assetsBaseURL}/${SubscriptionConstants.starBackground}',
                fit: BoxFit.cover,
                placeholder: (_, _) => const SizedBox(),
                // silent-ok: decorative; the page reads the same without it.
                errorWidget: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
