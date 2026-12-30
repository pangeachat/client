import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:fluffychat/widgets/open_in_app_bar_inset/open_in_app_bar_height_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/widgets/open_in_app_bar_inset/open_in_app_bar_height_web.dart'
    as platform;

/// Keeps the app's content out from under the "Open in app" bar a phone's
/// browser shows across the top of the page (web/index.html).
///
/// The page draws the bar over the Flutter view, so the app treats it like a
/// phone's status bar: its height joins the top safe-area inset, and every
/// surface that already stays clear of a status bar stays clear of the bar.
/// The view itself keeps the whole window, because the engine sizes it and
/// reads the keyboard's height from the browser's viewport, not from the
/// element it sits in; a shorter host element would cut off the app's bottom.
///
/// The MediaQuery stays in the tree at height 0, so closing the bar moves the
/// app up without rebuilding it from scratch.
class OpenInAppBarInset extends StatelessWidget {
  final Widget child;

  /// The bar's height in logical pixels, 0 when there is none.
  final ValueListenable<double> barHeight;

  OpenInAppBarInset({
    required this.child,
    ValueListenable<double>? barHeight,
    super.key,
  }) : barHeight = barHeight ?? platform.openInAppBarHeight;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: barHeight,
    child: child,
    builder: (context, height, child) {
      final media = MediaQuery.of(context);
      final bar = EdgeInsets.only(top: height);
      return MediaQuery(
        data: media.copyWith(
          padding: media.padding + bar,
          viewPadding: media.viewPadding + bar,
        ),
        child: child!,
      );
    },
  );
}
