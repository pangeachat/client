import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';

/// Where a bot call stands, as the avatar shows it. Who is talking inside a
/// live call is read from the two voice levels, not passed in.
enum BotCallAvatarPhase { connecting, live, reconnecting, ended }

/// Pangea Bot in a live call: the mascot's own Rive face ([BotFace]), moved
/// as a whole by Flutter so it reads as listening, talking and waiting.
///
/// The asset has no mouth, look or talk inputs (only expression triggers and
/// a colour), so speech is carried by body motion and a ring that follows
/// the bot's voice. The levels arrive about every 100 ms; they are read once
/// per frame and smoothed here, so nothing above this widget rebuilds for
/// them and the face never pops between samples.
class BotCallAvatar extends StatefulWidget {
  final BotCallAvatarPhase phase;

  /// The bot's voice level, 0 to 1, as the connection reports it.
  final ValueListenable<double> botLevel;

  /// The learner's microphone level, 0 to 1 (0 while muted).
  final ValueListenable<double> micLevel;

  /// The square the avatar fills, ring included. The face takes about three
  /// quarters of it, leaving room for the ring to grow.
  final double size;

  const BotCallAvatar({
    required this.phase,
    required this.botLevel,
    required this.micLevel,
    this.size = 140,
    super.key,
  });

  /// The mascot's purple in every theme: the app's default seed. The theme's
  /// own colours can't be used, since Android's dynamic colour can make the
  /// scheme grey, and the call panel is dark in both themes anyway. On the
  /// panel's near-black it holds about 4:1.
  static final Color brandPurple = Color(
    AppSettings.colorSchemeSeedInt.defaultValue,
  );

  /// The same purple, desaturated and darkened, for a call reconnecting.
  static final Color mutedPurple = () {
    final hsl = HSLColor.fromColor(brandPurple);
    return hsl
        .withSaturation(hsl.saturation * 0.45)
        .withLightness(hsl.lightness * 0.8)
        .toColor();
  }();

  @override
  State<BotCallAvatar> createState() => _BotCallAvatarState();
}

/// One motion language for every state: the app's own transition length for
/// blends between states, and two slow loops (breath, glance) shared by all.
abstract class _Motion {
  /// How long a change of state takes to blend in, the app's standard
  /// transition. Used as a time constant, so a blend is ~95% done in 3x.
  static final double blend =
      FluffyThemes.animationDuration.inMicroseconds / 1e6 / 3;

  /// Voice envelope: quick to rise with a syllable, slower to let go, then a
  /// short second pass that rounds off the 100 ms steps.
  static const double attack = 0.05;
  static const double release = 0.18;
  static const double round = 0.06;

  static const double breathPeriod = 4.2;
  static const double glancePeriod = 3.6;

  /// The happy beat when the call connects; settled inside a second.
  static const double beat = 0.8;

  /// When the bot is asked back to rest after the glad emote. The emote
  /// (green ears, 2 s in the asset) swallows `idle` until it has played out:
  /// measured, idle is lost at 1.5 s and lands at 2.08 s. So the body beat
  /// settles inside a second and the ears fade on the emote's own clock.
  static const double gladFor = 2.1;
}

class _BotCallAvatarState extends State<BotCallAvatar>
    with SingleTickerProviderStateMixin, ReduceMotionState {
  late final Ticker _ticker;
  final _Pose _pose = _Pose();

  Duration _lastTick = Duration.zero;

  // Voice envelopes, two passes each.
  double _botRaw = 0, _bot = 0, _micRaw = 0, _mic = 0;

  // Hold timers, so a gap between words does not flip the state.
  double _speakingHold = 0, _listeningHold = 0;

  // State weights, blended so states cross-fade rather than switch.
  double _wConnect = 1, _wSpeak = 0, _wListen = 0, _wIdle = 0, _wWait = 0;

  /// Ticker time the happy beat started, or null.
  double? _beatAt;
  BotExpression _expression = BotExpression.idle;

  /// Reduce motion, as of the last build; read by [_onTick].
  bool _still = false;

  /// Whether the face may drop in when its animation loads. Only on the
  /// call's first appearance: a learner who turns reduced motion off mid-call
  /// sees the face come alive in place, not fall in from above.
  bool _entrance = true;
  bool? _lastStill;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(BotCallAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase == BotCallAvatarPhase.connecting &&
        widget.phase == BotCallAvatarPhase.live) {
      // Connected: a short glad beat, the mascot's own green-ear emote with
      // a little lift, released back to rest by [_onTick].
      _beatAt = _lastTick.inMicroseconds / 1e6;
      _expression = BotExpression.gold;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pose.dispose();
    super.dispose();
  }

  /// A connection level made perceptual: a floor for line noise, then a
  /// square root so quiet speech still moves the face.
  static double _loudness(double raw) {
    if (!raw.isFinite) return 0;
    return math.sqrt(((raw - 0.008) / 0.25).clamp(0.0, 1.0));
  }

  static double _toward(double from, double to, double dt, double tau) =>
      from + (to - from) * (1 - math.exp(-dt / tau));

  void _onTick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = elapsed;
    final t = elapsed.inMicroseconds / 1e6;

    final bot = _loudness(widget.botLevel.value);
    final mic = _loudness(widget.micLevel.value);
    _botRaw = _toward(
      _botRaw,
      bot,
      dt,
      bot > _botRaw ? _Motion.attack : _Motion.release,
    );
    _bot = _toward(_bot, _botRaw, dt, _Motion.round);
    _micRaw = _toward(
      _micRaw,
      mic,
      dt,
      mic > _micRaw ? _Motion.attack : _Motion.release,
    );
    _mic = _toward(_mic, _micRaw, dt, _Motion.round);

    final live = widget.phase == BotCallAvatarPhase.live;
    _speakingHold = _bot > 0.12
        ? 0.35
        : math.max(0, _speakingHold - dt).toDouble();
    final speaking = live && _speakingHold > 0;
    _listeningHold = !speaking && _mic > 0.1
        ? 0.6
        : math.max(0, _listeningHold - dt).toDouble();
    final listening = live && !speaking && _listeningHold > 0;

    final connecting = widget.phase == BotCallAvatarPhase.connecting;
    final waiting = widget.phase == BotCallAvatarPhase.reconnecting;
    final idle = !connecting && !waiting && !speaking && !listening;
    _wConnect = _toward(_wConnect, connecting ? 1 : 0, dt, _Motion.blend);
    _wSpeak = _toward(_wSpeak, speaking ? 1 : 0, dt, _Motion.blend);
    _wListen = _toward(_wListen, listening ? 1 : 0, dt, _Motion.blend);
    _wIdle = _toward(_wIdle, idle ? 1 : 0, dt, _Motion.blend);
    _wWait = _toward(_wWait, waiting ? 1 : 0, dt, _Motion.blend);

    final beatAt = _beatAt;
    var beat = 0.0;
    if (beatAt != null) {
      final p = (t - beatAt) / _Motion.beat;
      if (p < 1) beat = math.sin(math.pi * Curves.easeOutCubic.transform(p));
      if (t - beatAt >= _Motion.gladFor) {
        _beatAt = null;
        if (mounted) setState(() => _expression = BotExpression.idle);
      }
    }

    _pose.update(
      t: t,
      bot: _bot,
      mic: _mic,
      connect: _wConnect,
      speak: _wSpeak,
      listen: _wListen,
      idle: _wIdle,
      wait: _wWait,
      beat: beat,
      still: _still,
    );
  }

  @override
  Widget build(BuildContext context) {
    final still = _still = reduceMotion;
    if (_lastStill != null && _lastStill != still) _entrance = false;
    _lastStill = still;
    final size = widget.size;
    // Waiting is muted, not alarming: the same purple, dimmed.
    final fill = widget.phase == BotCallAvatarPhase.reconnecting
        ? BotCallAvatar.mutedPurple
        : BotCallAvatar.brandPurple;

    final face = RepaintBoundary(
      child: BotFace(
        width: size * 0.74,
        expression: _expression,
        forceColor: fill,
        // With reduced motion the face is the asset's still picture in the
        // same colour: the animation's own idle loop (blinks, small moves)
        // would otherwise run for the whole call on a phone (#10243).
        animate: !still,
        // The drop-in reads as waking up; see [_entrance].
        playEntrance: _entrance,
      ),
    );

    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _RingPainter(_pose, BotCallAvatar.brandPurple),
              ),
            ),
            AnimatedBuilder(
              animation: _pose,
              child: face,
              builder: (context, child) => Opacity(
                opacity: _pose.opacity,
                child: Transform(
                  // About the bot's feet, so squash and lean read as weight.
                  alignment: const Alignment(0, 0.7),
                  transform:
                      Matrix4.translationValues(
                          _pose.dx * size,
                          _pose.dy * size,
                          0,
                        )
                        ..rotateZ(_pose.rotation)
                        ..multiply(
                          Matrix4.diagonal3Values(
                            _pose.scaleX,
                            _pose.scaleY,
                            1,
                          ),
                        ),
                  child: child,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The face's pose and ring for the current frame, notified once per frame.
class _Pose extends ChangeNotifier {
  double scaleX = 1, scaleY = 1, rotation = 0, dx = 0, dy = 0, opacity = 1;

  /// Ring radius as a fraction of the avatar, its stroke alpha, and the
  /// alpha of the soft halo inside it.
  double ring = 0.37, ringAlpha = 0, halo = 0;

  void update({
    required double t,
    required double bot,
    required double mic,
    required double connect,
    required double speak,
    required double listen,
    required double idle,
    required double wait,
    required double beat,
    required bool still,
  }) {
    final breath = math.sin(2 * math.pi * t / _Motion.breathPeriod);
    final glance = math.sin(2 * math.pi * t / _Motion.glancePeriod);
    final calm = idle + listen + connect + wait * 0.6;

    // Talking: squash and stretch with the voice, a little lift on each
    // syllable.
    var sy = 1 + speak * 0.075 * bot;
    var sx = 1 - speak * 0.035 * bot;
    var y = -speak * 0.025 * bot;

    // Listening: a head tilt toward the learner, leaning in a touch, and a
    // small nod with their voice (well under the talking motion).
    var r = listen * (-0.07 - 0.02 * mic);
    var s = 1 + listen * (0.02 + 0.012 * mic);
    y -= listen * 0.008 * mic;

    // Connecting: a slow look around.
    r += connect * 0.05 * glance;
    final x = connect * 0.03 * glance;

    // Breathing under everything that is not talking.
    sy += calm * 0.012 * breath;
    sx -= calm * 0.006 * breath;

    // Waiting: settles a little lower and fades back.
    y += wait * 0.02;

    // The happy beat.
    s += 0.07 * beat;
    y -= 0.035 * beat;

    if (still) {
      scaleX = scaleY = 1;
      rotation = dx = dy = 0;
    } else {
      scaleX = sx * s;
      scaleY = sy * s;
      rotation = r;
      dx = x;
      dy = y;
    }
    opacity = 1 - 0.4 * wait;

    // The ring answers the voice in every mode, reduced motion included:
    // full for the bot, quiet for the learner, a faint breath at rest.
    final level = speak * bot + listen * 0.35 * mic;
    ring = 0.37 + 0.08 * level + (still ? 0 : calm * 0.006 * breath);
    ringAlpha =
        speak * (0.18 + 0.5 * bot) +
        listen * (0.1 + 0.15 * mic) +
        (idle + connect) * 0.08 * (still ? 1 : 0.75 + 0.25 * breath) +
        wait * 0.04;
    halo = speak * 0.22 * bot + listen * 0.06 * mic;
    notifyListeners();
  }
}

class _RingPainter extends CustomPainter {
  final _Pose pose;
  final Color color;

  _RingPainter(this.pose, this.color) : super(repaint: pose);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final side = size.shortestSide;
    final radius = pose.ring * side;
    if (pose.halo > 0.004) {
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: pose.halo.clamp(0.0, 1.0)),
              color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: radius)),
      );
    }
    if (pose.ringAlpha > 0.004) {
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, side * 0.018)
          ..color = color.withValues(alpha: pose.ringAlpha.clamp(0.0, 1.0)),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || !identical(old.pose, pose);
}
