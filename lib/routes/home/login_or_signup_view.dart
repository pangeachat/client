import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:carousel_slider/carousel_slider.dart';
import 'package:collection/collection.dart';
import 'package:flutter_svg/svg.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';
import 'package:fluffychat/pangea/common/widgets/whole_word_text.dart';
import 'package:fluffychat/routes/home/pangea_logo_svg.dart';
import 'package:fluffychat/routes/home/welcome_carousel_controls.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';

class LoginOrSignupView extends StatefulWidget {
  /// For tests: the invitation look-up the course card uses.
  final StudentInvitationApi? invitationApi;

  const LoginOrSignupView({super.key, this.invitationApi});

  @override
  State<LoginOrSignupView> createState() => _LoginOrSignupViewState();
}

class _LoginOrSignupViewState extends State<LoginOrSignupView>
    with ReduceMotionState {
  static const _mobileRatioBreakpoint = 1.75;

  /// The font size the app theme gives an [ElevatedButton].
  static const _buttonFontSize = 16.0;

  static const _topGap = 32.0;

  final CarouselSliderController _carouselController =
      CarouselSliderController();

  int _currentIndex = 0;

  /// Whether the person stopped the slides: with the pause button, or by
  /// moving to a slide themselves, which shows they are steering.
  bool _stoppedByPerson = false;

  bool get _autoPlay => !reduceMotion && !_stoppedByPerson;

  MouseTracker get _mouseTracker => RendererBinding.instance.mouseTracker;

  @override
  void initState() {
    super.initState();
    _mouseTracker.addListener(_onMouseConnectionChanged);
  }

  @override
  void dispose() {
    _mouseTracker.removeListener(_onMouseConnectionChanged);
    super.dispose();
  }

  // A mouse counts as connected from its first movement, which may come
  // after the page is drawn.
  void _onMouseConnectionChanged() {
    if (mounted) setState(() {});
  }

  bool _hoveringCarousel = false;
  bool _playButtonFocused = false;

  /// The pause button shows while the pointer is over the carousel. It also
  /// shows whenever that could leave someone without it: with no mouse to
  /// hover with, while the keyboard is on it, and while the slides are
  /// paused, so the way to start them again is in view.
  bool get _showPlayButton =>
      _hoveringCarousel ||
      _playButtonFocused ||
      _stoppedByPerson ||
      !_mouseTracker.mouseIsConnected;

  void _onPageChanged(int index, CarouselPageChangedReason reason) {
    if (!mounted) return;
    setState(() {
      _currentIndex = index;
      // Any change the timer did not make is the person's. The carousel
      // reports only some of those as manual: not a swipe that interrupts a
      // timed change, a screen reader's scroll or a trackpad's.
      if (reason != CarouselPageChangedReason.timed) _stoppedByPerson = true;
    });
  }

  void _showSlide(int index) {
    setState(() => _stoppedByPerson = true);
    if (reduceMotion) {
      _carouselController.jumpToPage(index);
    } else {
      _carouselController.animateToPage(index);
    }
  }

  void _setPlaying(bool playing) => setState(() => _stoppedByPerson = !playing);

  /// Slide 1 carries the brand line inside its image, so it has no headline.
  List<String?> get _labels => [
    null,
    L10n.of(context).explorePlayAndLearn,
    L10n.of(context).conversationFromDayOne,
    L10n.of(context).builtForConnection,
    L10n.of(context).aiWhenYouNeedIt,
    L10n.of(context).practiceTailoredForYou,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final isMobile = size.height / size.width > _mobileRatioBreakpoint;
    // The wide slide 1 bakes its brand text into the artwork, so it ships in
    // a per-theme variant: dark text for light mode, light text for dark.
    final slide1Suffix = theme.brightness == Brightness.dark
        ? '_Dark'
        : '_Light';
    final imageUrls = List.generate(
      6,
      (i) =>
          '${AppConfig.assetsBaseURL}/Carousel_${i + 1}_${isMobile ? 'ratio4x5' : 'ratio2x1'}_V5${i == 0 ? slide1Suffix : ''}.png',
    );

    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).welcome),
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (isMobile)
              SvgPicture.asset(
                theme.brightness == Brightness.dark
                    ? 'assets/pangea/world-map-background-dark.svg'
                    : 'assets/pangea/world-map-background.svg',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              )
            else ...[
              ColoredBox(color: theme.colorScheme.surface),
              Image.asset(
                'assets/pangea/star_background.png',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
            ],
            SafeArea(
              child: Column(
                children: [
                  // The buttons below are laid out at their natural size, so
                  // they can never be pushed off screen; everything above
                  // them shares the height that is left.
                  Expanded(
                    child: ListenableBuilder(
                      listenable: SpaceCodeRepo.changes,
                      builder: (context, _) {
                        final invitation = SpaceCodeRepo.arrivedInvitation;
                        return LayoutBuilder(
                          builder: (context, space) => Column(
                            children: [
                              const SizedBox(height: _topGap),
                              // The carousel is the flexible element: it
                              // absorbs whatever height the course card
                              // leaves, and gives way to the card when that
                              // is too little for a slide.
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, room) {
                                    final carouselHeight = math.max(
                                      0.0,
                                      room.maxHeight -
                                          WelcomeCarouselControls.height,
                                    );
                                    if (invitation != null &&
                                        carouselHeight <
                                            _LoginCarousel.minHeight) {
                                      return const SizedBox.shrink();
                                    }
                                    return MouseRegion(
                                      onEnter: (_) => setState(
                                        () => _hoveringCarousel = true,
                                      ),
                                      onExit: (_) => setState(
                                        () => _hoveringCarousel = false,
                                      ),
                                      child: Stack(
                                        children: [
                                          // Fills the width, so the button is
                                          // placed from the room's edge.
                                          Positioned.fill(
                                            child: Column(
                                              children: [
                                                Expanded(
                                                  child: _LoginCarousel(
                                                    isMobile: isMobile,
                                                    maxHeight: carouselHeight,
                                                    width: room.maxWidth,
                                                    imageUrls: imageUrls,
                                                    labels: _labels,
                                                    brandLine: L10n.of(
                                                      context,
                                                    ).learnLanguageWhileTexting,
                                                    initialPage: _currentIndex,
                                                    autoPlay: _autoPlay,
                                                    onPageChange:
                                                        _onPageChanged,
                                                    controller:
                                                        _carouselController,
                                                  ),
                                                ),
                                                WelcomeCarouselControls(
                                                  count: imageUrls.length,
                                                  current: _currentIndex,
                                                  onSelect: _showSlide,
                                                ),
                                              ],
                                            ),
                                          ),
                                          // The bottom right corner of the
                                          // slide: level with the headline
                                          // under a wide slide, and with the
                                          // dots under a narrow one, whose
                                          // image reaches the row of dots.
                                          if (!reduceMotion)
                                            PositionedDirectional(
                                              end: _LoginCarousel.playButtonEnd(
                                                dotCount: imageUrls.length,
                                                isMobile: isMobile,
                                                width: room.maxWidth,
                                                height: carouselHeight,
                                              ),
                                              bottom:
                                                  WelcomeCarouselControls
                                                      .height +
                                                  _LoginCarousel.playButtonBottom(
                                                    isMobile: isMobile,
                                                    width: room.maxWidth,
                                                    height: carouselHeight,
                                                  ),
                                              child: Focus(
                                                canRequestFocus: false,
                                                skipTraversal: true,
                                                onFocusChange: (focused) =>
                                                    setState(
                                                      () => _playButtonFocused =
                                                          focused,
                                                    ),
                                                child: AnimatedOpacity(
                                                  // Hidden from sight only: a screen
                                                  // reader and the keyboard still
                                                  // reach the button.
                                                  alwaysIncludeSemantics: true,
                                                  opacity: _showPlayButton
                                                      ? 1.0
                                                      : 0.0,
                                                  duration: reduceMotion
                                                      ? Duration.zero
                                                      : FluffyThemes
                                                            .animationDuration,
                                                  child:
                                                      WelcomeCarouselPlayButton(
                                                        playing: _autoPlay,
                                                        onPlayingChanged:
                                                            _setPlaying,
                                                      ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // A visitor who arrived from an emailed
                              // invitation (a teacher's claim link or a
                              // student's seat) sees the course and the
                              // address to use before choosing Get started or
                              // Login (signup-and-login.instructions.md §
                              // Arriving with a class code; #10105). A plain
                              // class link adds nothing here. The card
                              // scrolls only when the whole space is too
                              // short for it.
                              if (invitation != null)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: math.max(
                                      0.0,
                                      space.maxHeight - _topGap,
                                    ),
                                  ),
                                  child: SingleChildScrollView(
                                    child: Center(
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 400,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            24,
                                            0,
                                            24,
                                            16,
                                          ),
                                          child: InvitationNotice(
                                            key: ValueKey(
                                              invitation.invitationId,
                                            ),
                                            pending: invitation,
                                            place:
                                                InvitationNoticePlace.welcome,
                                            api: widget.invitationApi,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  Center(
                    child: Container(
                      // Grows with the buttons' text, so their labels keep to
                      // one line for as long as the screen has room.
                      constraints: BoxConstraints(
                        maxWidth:
                            300 *
                            math.max(
                              1.0,
                              MediaQuery.textScalerOf(
                                context,
                              ).factorAt(_buttonFontSize),
                            ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8.0,
                          children: [
                            ElevatedButton(
                              onPressed: () => context.go('/home/signup'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: theme.colorScheme.primary,
                                foregroundColor: theme.colorScheme.onPrimary,
                              ),
                              child: WholeWordText(
                                L10n.of(context).getStarted,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                foregroundColor: theme.colorScheme.onSurface,
                                backgroundColor: theme.colorScheme.surface
                                    .withValues(alpha: 0.4),
                              ),
                              onPressed: () => context.go('/home/login'),
                              child: WholeWordText(
                                L10n.of(context).loginToAccount,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginCarousel extends StatelessWidget {
  /// Reserved space above the narrow slide image for a two-line headline:
  /// one line at size 24 measures 29, so two plus breathing room comes to 64.
  /// The strip grows past this when scaled text needs it, rather than clipping.
  static const double _headlineStripHeight = 64.0;

  /// Below this height a headline leaves its slide's image too little room,
  /// so the welcome screen leaves the carousel out to fit a course card.
  static const double minHeight = 2 * _headlineStripHeight;

  /// The wide layout's headline: one line, and the gap between it and the
  /// image above.
  static const double _wideHeadlineHeight = 30.0;
  static const double _wideHeadlineGap = 24.0;

  /// Wide slides cap at the width where FluffyThemes switches to column mode,
  /// so this screen changes character at the same width as the rest of the app.
  static const double _wideSlideMaxWidth =
      FluffyThemes.columnWidth * 2 + FluffyThemes.navRailWidth;

  static const Duration _autoPlayInterval = Duration(seconds: 8);

  /// A wide slide's shape: the carousel takes this share of its width as
  /// height, centred in the room it has.
  static const double _wideAspectRatio = 16 / 9;

  /// The wide slide art is twice as wide as tall, with a clear margin of
  /// this share of its width either side of the pictured card.
  static const double _wideArtAspectRatio = 2.0;
  static const double _wideArtMargin = 0.09;

  static const double _playButtonInset = 12.0;

  /// The size of a wide slide in a carousel given [width] by [height]: the
  /// carousel takes the whole height and as much width as its shape allows,
  /// and a slide is centred in it.
  static Size _wideSlideSize(double width, double height) {
    final carouselWidth = math.min(width, height * _wideAspectRatio);
    return Size(
      math.min(carouselWidth, _wideSlideMaxWidth),
      math.min(height, carouselWidth / _wideAspectRatio),
    );
  }

  /// The width of the picture in a wide slide of [slide] size.
  static double _wideArtWidth(Size slide) => math.min(
    slide.width,
    math.max(0.0, slide.height - _wideHeadlineGap - _wideHeadlineHeight) *
        _wideArtAspectRatio,
  );

  /// The room the pause button takes at the end of a wide slide's headline
  /// line, in a carousel given [width] by [height].
  static double _wideHeadlineInsetFor(double width, double height) {
    final slide = _wideSlideSize(width, height);
    final artWidth = _wideArtWidth(slide);
    return (slide.width - artWidth) / 2 +
        artWidth * _wideArtMargin +
        WelcomeCarouselPlayButton.size +
        _playButtonInset;
  }

  /// Whether the pause button sits at the end of the headline's line. It
  /// does under a wide slide with room for it. Under a narrow slide, whose
  /// picture reaches the bottom, and under a wide slide so small that the
  /// button would take over half the headline's line, it sits at the end of
  /// the row of dots instead.
  static bool _playButtonBesideHeadline({
    required bool isMobile,
    required double width,
    required double height,
  }) =>
      !isMobile &&
      _wideHeadlineInsetFor(width, height) <=
          _wideSlideSize(width, height).width / 4;

  /// How far above the carousel's bottom edge the pause button sits.
  static double playButtonBottom({
    required bool isMobile,
    required double width,
    required double height,
  }) {
    const size = WelcomeCarouselPlayButton.size;
    if (!_playButtonBesideHeadline(
      isMobile: isMobile,
      width: width,
      height: height,
    )) {
      return -(WelcomeCarouselControls.height + size) / 2;
    }
    final slide = _wideSlideSize(width, height);
    return (height - slide.height) / 2 + (_wideHeadlineHeight - size) / 2;
  }

  /// How far in from the carousel's end edge the pause button sits: beside
  /// the headline, under the end edge of the slide's pictured card.
  static double playButtonEnd({
    required bool isMobile,
    required int dotCount,
    required double width,
    required double height,
  }) {
    if (!_playButtonBesideHeadline(
      isMobile: isMobile,
      width: width,
      height: height,
    )) {
      // At the end of the slide, which is the window's end in the narrow
      // layout.
      // A short slide is narrower than the row of dots, so the button stops
      // at the last dot and never covers one.
      final slideWidth = isMobile ? width : _wideSlideSize(width, height).width;
      final clearOfDots =
          (width - WelcomeCarouselControls.dotsWidth(dotCount)) / 2 -
          WelcomeCarouselPlayButton.size;
      return math.max(
        0.0,
        math.min((width - slideWidth) / 2 + _playButtonInset, clearOfDots),
      );
    }
    final artWidth = _wideArtWidth(_wideSlideSize(width, height));
    return (width - artWidth) / 2 + artWidth * _wideArtMargin;
  }

  /// Kept clear at both ends of a wide slide's headline line, so the
  /// headline stays centred and wraps before it reaches the pause button.
  double get _wideHeadlineInset =>
      _playButtonBesideHeadline(
        isMobile: isMobile,
        width: width,
        height: maxHeight,
      )
      ? _wideHeadlineInsetFor(width, maxHeight)
      : 0.0;

  final bool isMobile;

  /// The height there is for a slide. A headline that would need more of it
  /// shrinks, rather than be cut off.
  final double maxHeight;

  /// The width the carousel has.
  final double width;
  final List<String> imageUrls;
  final List<String?> labels;

  /// The text slide 1 draws inside its image. A headline names its slide's
  /// image for screen readers; slide 1 has none, so this names it instead.
  final String brandLine;

  /// The slide shown when the carousel is built again, after a course card
  /// or a change of layout took it away, so it matches the dots.
  final int initialPage;

  /// Whether the slides advance on their own.
  final bool autoPlay;
  final void Function(int index, CarouselPageChangedReason reason) onPageChange;
  final CarouselSliderController controller;

  const _LoginCarousel({
    required this.isMobile,
    required this.maxHeight,
    required this.width,
    required this.imageUrls,
    required this.labels,
    required this.brandLine,
    required this.initialPage,
    required this.autoPlay,
    required this.onPageChange,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.widthOf(context);

    if (isMobile) {
      // Natural height is the full-width 4:5 slide plus the headline strip.
      // When the window is shorter than that, the cap lets the carousel
      // shrink and the slide image scales down instead of hiding the buttons.
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: screenWidth * 1.25 + _headlineStripHeight,
          ),
          child: SizedBox(
            width: screenWidth,
            child: CarouselSlider(
              items: imageUrls
                  .mapIndexed(
                    (index, imageUrl) => Column(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: _headlineStripHeight,
                            maxHeight: math.max(
                              _headlineStripHeight,
                              maxHeight,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                            child: labels[index] == null
                                ? const SizedBox.shrink()
                                : _SlideHeadline(labels[index]!),
                          ),
                        ),
                        Expanded(
                          child: Semantics(
                            label: labels[index] == null ? brandLine : null,
                            child: CachedNetworkImage(
                              imageUrl: imageUrl,
                              width: double.infinity,
                              fit: BoxFit.contain,
                              errorWidget: (context, url, error) =>
                                  Center(child: PangeaLogoSvg(width: 128.0)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                  .toList(),
              carouselController: controller,
              options: CarouselOptions(
                height: double.infinity,
                viewportFraction: 1.0,
                initialPage: initialPage,
                autoPlay: autoPlay,
                autoPlayInterval: _autoPlayInterval,
                onPageChanged: onPageChange,
              ),
            ),
          ),
        ),
      );
    }

    // Desktop
    return CarouselSlider(
      items: imageUrls
          .mapIndexed(
            (index, imageUrl) => ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _wideSlideMaxWidth),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: Semantics(
                      label: labels[index] == null ? brandLine : null,
                      child: CachedNetworkImage(
                        imageUrl: imageUrl,
                        width: double.infinity,
                        fit: BoxFit.contain,
                        errorWidget: (context, url, error) =>
                            Center(child: PangeaLogoSvg(width: 256.0)),
                      ),
                    ),
                  ),
                  const SizedBox(height: _wideHeadlineGap),
                  // Reserve roughly one headline line so slide 1, which has
                  // no headline, keeps its image aligned with the others.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: _wideHeadlineHeight,
                      maxHeight: math.max(
                        _wideHeadlineHeight,
                        maxHeight - _wideHeadlineGap,
                      ),
                    ),
                    // A long headline wraps before it reaches the pause
                    // button at the end of its line.
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: _wideHeadlineInset,
                      ),
                      child: labels[index] == null
                          ? const SizedBox.shrink()
                          : _SlideHeadline(labels[index]!),
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      carouselController: controller,
      options: CarouselOptions(
        aspectRatio: _wideAspectRatio,
        viewportFraction: 1.0,
        initialPage: initialPage,
        autoPlay: autoPlay,
        autoPlayInterval: _autoPlayInterval,
        onPageChanged: onPageChange,
      ),
    );
  }
}

/// A slide headline punched out of the backdrop: a fill in the primary brand
/// tone over a stroke in the surface colour, so it stays legible over the map
/// in light mode and dark mode alike.
class _SlideHeadline extends StatelessWidget {
  final String text;

  const _SlideHeadline(this.text);

  static const _style = TextStyle(
    fontSize: 24.0,
    fontWeight: FontWeight.w600,
    height: 29 / 24,
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        ExcludeSemantics(
          child: WholeWordText(
            text,
            style: _style.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 3
                ..strokeJoin = StrokeJoin.round
                ..color = colorScheme.surface,
            ),
          ),
        ),
        WholeWordText(text, style: _style.copyWith(color: colorScheme.primary)),
      ],
    );
  }
}
