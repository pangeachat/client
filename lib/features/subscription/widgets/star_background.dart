import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:universal_html/html.dart' as html;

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
  /// Whether the page runs to the bottom edge of the screen, behind the home
  /// indicator or navigation bar. A page in the workspace shell stops above it.
  final bool reachesScreenBottom;

  const StarBackground({super.key, this.reachesScreenBottom = false});

  /// How much the keyboard has shortened the page: all that it covers, less the
  /// home indicator's strip where the page never reached into it. Read from the
  /// window, as a [Scaffold] hides the keyboard from the body it resizes.
  double _heightBehindKeyboard(BuildContext context) {
    final view = View.of(context);
    final stripBelowPage = reachesScreenBottom ? 0.0 : view.viewPadding.bottom;
    final reported =
        math.max(0, view.viewInsets.bottom - stripBelowPage) /
        view.devicePixelRatio;

    // Chrome on Android takes away its own bar above the keyboard first, and
    // the keyboard a moment later. If the field has lost focus by then, the web
    // engine reports no keyboard in between: it gives the app only the part of
    // the browser's window that is still in sight. The installed app has no
    // such window, and reads null here.
    final windowHeight = html.window.innerHeight;
    if (windowHeight == null ||
        defaultTargetPlatform != TargetPlatform.android) {
      return reported;
    }
    final appHeight = view.physicalSize.height / view.devicePixelRatio;
    // The larger of the two, not their sum: just after the field loses focus,
    // both hold the whole keyboard.
    return math.max(reported, windowHeight - appHeight);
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
