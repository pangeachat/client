import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/embed_pointer_shield.dart';
import 'package:fluffychat/utils/platform_infos.dart';

/// Covers the whole app with a request to turn the phone upright while the app
/// is in landscape on a phone, where most pages have no room for their content.
///
/// The iOS and Android apps lock phones to portrait (main.dart), so in practice
/// this is what a phone's browser shows, since a web page cannot lock the
/// screen.
///
/// The app stays mounted and running underneath, so a call, a recording or a
/// half-written message carries on and is there when the phone is upright. It
/// also keeps its upright size, because a page laid out sideways can lose the
/// learner's place: the course page scrolls back to its top.
///
/// Mounted above the router's Navigator, so nothing here may need an Overlay.
class SidewaysPhoneCover extends StatefulWidget {
  final Widget child;

  const SidewaysPhoneCover({required this.child, super.key});

  /// Every phone's screen is narrower than this across its short side, and
  /// every tablet's is at least this wide.
  static const double _tabletShortSide = 600;

  /// Whether an app window of [window] on a screen of [screen], both in
  /// logical pixels, is on a phone held sideways.
  ///
  /// A window wider than it is tall is not enough: an open keyboard or split
  /// screen makes an upright phone's window short, but never wider than the
  /// screen's short side. The screen may be reported either way round.
  @visibleForTesting
  static bool isSidewaysPhone({required Size window, required Size screen}) =>
      PlatformInfos.isPhoneOrTabletSystem &&
      screen.shortestSide < _tabletShortSide &&
      // A foldable opened after launch still reports its folded screen on web.
      window.height < _tabletShortSide &&
      window.width > window.height &&
      window.width > screen.shortestSide;

  @override
  State<SidewaysPhoneCover> createState() => _SidewaysPhoneCoverState();
}

class _SidewaysPhoneCoverState extends State<SidewaysPhoneCover> {
  /// The app's measurements when it was last uncovered. Null until then, so an
  /// app opened sideways is laid out sideways until the phone is upright.
  MediaQueryData? _uncovered;

  /// The screen in logical pixels. Flutter web already reports it in those
  /// (and reads it once, at launch); the apps report physical pixels.
  static Size _screenOf(BuildContext context) {
    final display = View.of(context).display;
    return kIsWeb ? display.size : display.size / display.devicePixelRatio;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final covered = SidewaysPhoneCover.isSidewaysPhone(
      window: media.size,
      screen: _screenOf(context),
    );
    if (!covered) _uncovered = media;
    final appMedia = _uncovered ?? media;
    // Null leaves the app filling the window as usual.
    final heldSize = covered ? appMedia.size : null;
    // The wrappers stay in place either way: adding or removing one would
    // rebuild the app from scratch and end a call or recording.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: covered,
          child: ExcludeSemantics(
            excluding: covered,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: heldSize?.width,
              maxWidth: heldSize?.width,
              minHeight: heldSize?.height,
              maxHeight: heldSize?.height,
              child: MediaQuery(data: appMedia, child: widget.child),
            ),
          ),
        ),
        if (covered) ...[const EmbedPointerShield(), const _TurnUprightCard()],
      ],
    );
  }
}

class _TurnUprightCard extends StatelessWidget {
  const _TurnUprightCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                Icon(
                  Symbols.screen_rotation,
                  size: 64,
                  color: theme.colorScheme.primary,
                ),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    L10n.of(context).turnPhoneUpright,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
