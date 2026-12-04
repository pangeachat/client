import 'dart:math';

import 'package:audioplayers/audioplayers.dart';

import 'package:fluffychat/config/setting_keys.dart';

class ClickPlayer {
  /// Long enough to hear the click, which falls silent before the end of its
  /// file. Timed here because Android reports no end for a low latency sound.
  static const Duration _audibleLength = Duration(seconds: 1);

  late AudioPlayer _player;

  /// The latest click, from loading its sound until it has been heard.
  Future<void>? _click;

  ClickPlayer() {
    _player = AudioPlayer();
    _player.setPlayerMode(PlayerMode.lowLatency);
    _player.setVolume(min(0.5, AppSettings.volume.value));
  }

  /// Returns its own future, not [_click]: [dispose] handles an error on that
  /// one, which would keep a failed click from being reported.
  Future<void> play() async {
    final click = _click = _play();
    await click;
  }

  Future<void> _play() async {
    await _player.stop();
    await _player.play(AssetSource('sounds/click.mp3'));
    await Future.delayed(_audibleLength);
  }

  /// Lets a click in progress be heard first: pressing a button often removes
  /// it from the screen, and disposing the player cuts off its sound.
  Future<void> dispose() async {
    try {
      await _click;
    } catch (_) {
      // silent-ok: the future [play] returned carries this error too.
    }
    await _player.dispose();
  }
}
