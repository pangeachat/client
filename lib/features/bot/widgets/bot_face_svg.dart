import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:rive/rive.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

enum BotExpression { gold, nonGold, addled, idle, surprised }

extension BotExpressionTrigger on BotExpression {
  /// Name of the trigger in the asset's view model that plays this
  /// expression. Every emote holds until `idle` fires again.
  String get trigger {
    switch (this) {
      case BotExpression.gold:
        return 'goldEmote';
      case BotExpression.nonGold:
        return 'nonGoldEmote';
      case BotExpression.surprised:
        return 'surprised';
      case BotExpression.addled:
        return 'addled';
      case BotExpression.idle:
        return 'idle';
    }
  }
}

/// The decoded asset and its rendered resting poses, shared by every bot face.
///
/// A bot face used to decode the asset for itself, at ~3.5ms a time, and any
/// surface that did not want an animation fetched a PNG over the network
/// instead. Both are per-widget costs on a screen that can show a dozen bots,
/// and the PNG was a second, separately authored picture of the same character
/// that could drift from the animation. So the asset is decoded once here, and
/// a still is drawn from that same asset for the surfaces that only need a
/// picture.
class _BotFaceAssets {
  _BotFaceAssets._();

  static const assetPath = 'assets/pangea/bot_faces/pangea_bot_databound.riv';
  static const stateMachineName = 'BotIconStateMachine';
  static const viewModelName = 'BotIconViewModel';

  /// Rendered wide enough to stay crisp on the largest bot face at the highest
  /// device pixel ratio; every use scales down from here. The largest are 140
  /// wide (onboarding) and about 104 (the bot call under reduced motion, which
  /// shows only the still), so 448 covers either at 3x.
  static const _stillSize = 448;

  static Future<File?>? _file;
  static final Map<int, Future<ui.Image?>> _stills = {};

  /// Never disposed: one file backs every bot face for the life of the app,
  /// and disposing it would invalidate artboards still on screen.
  static Future<File?> file() {
    return _file ??= () async {
      try {
        await RiveNative.init();
        final file = await File.asset(assetPath, riveFactory: Factory.flutter);
        if (file == null) {
          ErrorHandler.logError(
            e: Exception('Failed to decode bot face Rive asset'),
            data: {'asset': assetPath},
            level: SentryLevel.warning,
          );
        }
        return file;
      } catch (e, s) {
        // The 0.14 loader throws rather than returning null on some failures,
        // and an uncaught one here leaves every bot face awaiting a rejected
        // future: they would render empty and the failure would surface as an
        // unhandled error rather than the warning a missing bot face is.
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'asset': assetPath},
          level: SentryLevel.warning,
        );
        return null;
      }
    }();
  }

  /// The resting pose for [colour] and [expression], drawn from the asset.
  ///
  /// Cached per colour and expression, which is a handful of images for the
  /// life of the app. They are deliberately not disposed: they outlive any one
  /// widget and are cheaper to keep than to redraw.
  static Future<ui.Image?> still(Color colour, BotExpression expression) {
    final key = Object.hash(colour.toARGB32(), expression.index);
    return _stills[key] ??= _drawStill(colour, expression);
  }

  static Future<ui.Image?> _drawStill(
    Color colour,
    BotExpression expression,
  ) async {
    final file = await BotFaceAssetsAccess.file();
    if (file == null) return null;
    final artboard = file.defaultArtboard();
    if (artboard == null) return null;
    final machine = artboard.stateMachine(stateMachineName);
    if (machine == null) {
      artboard.dispose();
      return null;
    }

    final viewModel = file
        .viewModelByName(viewModelName)
        ?.createDefaultInstance();
    if (viewModel != null) {
      machine.bindViewModelInstance(viewModel);
      viewModel.color('botColor')?.value = colour;
    }

    // Past the entrance, then far enough into the expression for it to have
    // reached the pose it holds.
    BotFaceState.skipEnter(machine);
    viewModel?.trigger(expression.trigger)?.trigger();
    for (var i = 0; i < 90; i++) {
      machine.advanceAndApply(1 / 60);
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      const Rect.fromLTWH(0, 0, _stillSize * 1.0, _stillSize * 1.0),
    );
    final renderer = Renderer.make(canvas);
    renderer.save();
    renderer.align(
      Fit.cover,
      Alignment.center,
      AABB.fromValues(0, 0, _stillSize * 1.0, _stillSize * 1.0),
      artboard.bounds,
      1.0,
    );
    artboard.draw(renderer);
    renderer.restore();
    final image = await recorder.endRecording().toImage(_stillSize, _stillSize);

    machine.dispose();
    artboard.dispose();
    return image;
  }
}

/// Test seam for the shared file, so a test can assert one decode is shared.
@visibleForTesting
class BotFaceAssetsAccess {
  static Future<File?> file() => _BotFaceAssets.file();
  static Future<ui.Image?> still(Color colour, BotExpression expression) =>
      _BotFaceAssets.still(colour, expression);
}

class BotFace extends StatefulWidget {
  final double width;

  /// Body colour of the bot. Shading follows it automatically, and the eyes
  /// and metal parts stay neutral. Defaults to the brand purple.
  final Color? forceColor;
  final BotExpression expression;

  /// When false, draw the resting pose as a still instead of running the
  /// animation. The picture comes from the same asset, so an unanimated bot
  /// is the same bot. [Avatar] leaves this off for list rows, where a live
  /// state machine per row costs a frame budget for motion nobody is
  /// watching.
  final bool animate;

  /// When false, the bot appears already in place on his resting face instead
  /// of dropping in. For a face sitting inside other UI, such as a button,
  /// where the drop from above reads as out of place.
  final bool playEntrance;

  const BotFace({
    super.key,
    required this.width,
    required this.expression,
    this.forceColor,
    this.animate = true,
    this.playEntrance = true,
  });

  @override
  BotFaceState createState() => BotFaceState();
}

class BotFaceState extends State<BotFace> {
  /// The artboard plays a one-second Enter animation on load (the bot drops
  /// in), and any trigger fired during it is swallowed rather than queued.
  /// Measured against the asset: a trigger is lost at 60 frames and lands from
  /// 65 (~1.08s). A face that opens idle keeps Enter as its entrance and
  /// re-fires its expression after this delay; any other opening expression
  /// skips Enter, see [skipEnter].
  static const _enterSettle = Duration(milliseconds: 1250);
  static const _frameSeconds = 1 / 60;

  /// On web, how long a face animates after it loads or changes expression
  /// before it holds its current frame. Rive's web renderer leaks CanvasKit
  /// memory on every animated frame, so a face left animating filled the
  /// 2 GiB heap in under an hour and aborted the tab (#9286, CLIENT-EWG).
  /// Long enough for Enter, the idle re-fire at [_enterSettle], and the
  /// emote to land. Timed for the middle of the idle loop's still stretch
  /// between its blinks at 3.05s and 4.55s: a hold at 3s froze faces mid-blink.
  @visibleForTesting
  static const webAnimateFor = Duration(milliseconds: 3850);

  RiveWidgetController? _controller;
  ViewModelInstance? _viewModel;
  Timer? _settleTimer;
  Timer? _holdTimer;

  /// True while the asset decodes. Both callers of [_load] are followed by a
  /// build, so it is set without a setState.
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.animate) _load();
  }

  @override
  void didUpdateWidget(BotFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      // Avatar flips this per row, so the widget has to be able to drop the
      // animation and pick it back up rather than assuming the first value
      // holds for its lifetime.
      widget.animate ? _load() : _unload();
      return;
    }
    if (!widget.animate) return;
    if (oldWidget.expression != widget.expression) {
      _animateBriefly();
      _playExpression();
    }
    if (oldWidget.forceColor != widget.forceColor) _applyColour();
  }

  /// Drop the animation and fall back to the still.
  void _unload() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    setState(() {
      _controller?.dispose();
      _controller = null;
      _viewModel = null;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The seed change rebuilds the theme, and the Rive view model holds its
    // colour rather than reading one, so an already-running bot needs the new
    // colour pushed to it. The still path re-resolves on build.
    _applyColour();
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _holdTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _loading = true;
    try {
      await _loadAsset();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadAsset() async {
    final file = await BotFaceAssetsAccess.file();
    // The shared loader reports a failed decode once; a face that cannot draw
    // itself falls through to the still, which fails the same way.
    if (file == null) return;

    final controller = RiveWidgetController(
      file,
      stateMachineSelector: const StateMachineNamed(
        _BotFaceAssets.stateMachineName,
      ),
    );

    final viewModel = file
        .viewModelByName(_BotFaceAssets.viewModelName)
        ?.createDefaultInstance();
    if (viewModel == null) {
      // The asset is renderable but not steerable: it will animate on its own
      // and ignore colour and expression. Worth knowing about rather than
      // shipping a bot that silently stops reacting.
      ErrorHandler.logError(
        e: Exception(
          'Bot face Rive asset has no '
          '${_BotFaceAssets.viewModelName} view model',
        ),
        data: {'asset': _BotFaceAssets.assetPath},
        level: SentryLevel.warning,
      );
    } else {
      controller.stateMachine.bindViewModelInstance(viewModel);
    }

    // `animate` can have been turned off while the asset was decoding, so a
    // late load must not install a controller the widget no longer wants.
    if (!mounted || !widget.animate) {
      controller.dispose();
      return;
    }

    setState(() {
      _controller?.dispose();
      _controller = controller;
      _viewModel = viewModel;
    });

    _applyColour();
    _animateBriefly();
    _settleTimer?.cancel();
    if (widget.expression == BotExpression.idle && widget.playEntrance) {
      // Enter ends in idle on its own. The re-fire is for an expression that
      // changes while Enter is still swallowing triggers.
      _settleTimer = Timer(_enterSettle, () {
        if (mounted) _playExpression();
      });
      return;
    }
    // Otherwise skip Enter: a face opening on an emote would drop in wearing
    // its resting face and only change a second later, which reads as a
    // glitch on a dialog that opens addled; and a face asked not to play its
    // entrance appears already in place.
    skipEnter(controller.stateMachine);
    _playExpression();
    // Addled swaps on the next frame, so taking that frame now makes it the
    // first one painted. The other emotes ease in from the resting pose.
    controller.advance(_frameSeconds);
  }

  /// Runs [machine] through Enter, so the next trigger lands. Stepped a frame
  /// at a time because one large advance leaves the machine mid-Enter with
  /// the bot undrawn.
  @visibleForTesting
  static void skipEnter(StateMachine machine) {
    final frames = _enterSettle.inMicroseconds / 1e6 / _frameSeconds;
    for (var i = 0; i < frames; i++) {
      machine.advanceAndApply(_frameSeconds);
    }
  }

  /// The bot wears the learner's chosen colour: the seed itself, the swatch
  /// they tapped in Settings, Change your style, rather than a scheme role
  /// derived from it. The roles are tone-shifted per brightness, which in
  /// dark left the bot a pale lavender that read as washed out against the
  /// surfaces around it. Both the animation and the still resolve the colour
  /// here, so the two cannot disagree.
  ///
  /// Reading the setting rather than the theme is deliberate and narrow: this
  /// is the one surface that has to be the chosen colour exactly. Anything
  /// needing a colour that behaves against the surfaces takes a role.
  Color _colour(BuildContext context) {
    final forced = widget.forceColor;
    if (forced != null) return forced;
    // Depend on the theme before reading the seed. The seed is the value we
    // want, the swatch the learner tapped rather than a role tone-shifted
    // away from it, but a setting is not an inherited widget: without this
    // dependency nothing marks the bot dirty when the theme changes and it
    // keeps the colour it first drew.
    Theme.of(context);
    return Color(AppSettings.colorSchemeSeedInt.value);
  }

  void _applyColour() {
    final viewModel = _viewModel;
    if (viewModel == null) return;
    // Set rather than read: the Rive view model holds the value.
    viewModel.color('botColor')?.value = _colour(context);
  }

  void _playExpression() {
    _viewModel?.trigger(widget.expression.trigger)?.trigger();
  }

  /// On web, lets the face animate for [webAnimateFor], then holds its
  /// current frame. An inactive controller stops its ticker but still paints,
  /// so the face stays drawn; colour changes land on the next repaint.
  void _animateBriefly() {
    final controller = _controller;
    if (!kIsWeb || controller == null) return;
    controller.active = true;
    _holdTimer?.cancel();
    _holdTimer = Timer(webAnimateFor, () {
      if (mounted) _controller?.active = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.width,
      child: widget.animate ? _animated(context) : _still(context),
    );
  }

  Widget _animated(BuildContext context) {
    final controller = _controller;
    if (controller != null) {
      return RiveWidget(controller: controller, fit: Fit.cover);
    }
    // A face about to open on an emote waits out the decode empty rather than
    // flash the resting face and swap a moment later.
    if (_loading && widget.expression != BotExpression.idle) {
      return const SizedBox.shrink();
    }
    return _still(context);
  }

  Widget _still(BuildContext context) {
    return FutureBuilder<ui.Image?>(
      future: BotFaceAssetsAccess.still(_colour(context), widget.expression),
      builder: (context, snapshot) {
        final image = snapshot.data;
        if (image == null) return const SizedBox.shrink();
        return RawImage(
          image: image,
          width: widget.width,
          height: widget.width,
          fit: BoxFit.cover,
        );
      },
    );
  }
}
