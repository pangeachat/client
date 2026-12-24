import 'dart:async';

import 'package:flutter/foundation.dart';

/// The session call viewer's hold on the app's one audio player: which
/// player it started, under which recording's id, and how it gives it back.
///
/// Every finishing or failing load acts only on the player instance that load
/// started: when the viewer has since moved to another recording, the stale
/// instance is disposed and nothing else is touched. Generic over the player
/// so the rules can be tested without a real audio engine.
class SessionCallPlayerSlot<P extends Object> {
  /// The app's shared player and the id it is owned under.
  final P? Function() readShared;
  final void Function(P? player) writeShared;
  final ValueNotifier<String?> ownership;

  final P Function() create;
  final Future<void> Function(P player) pause;
  final Future<void> Function(P player) dispose;

  /// Whether the viewer is still open.
  final bool Function() isAlive;

  /// Hands a freshly started player to the viewer (its position and state
  /// streams).
  final void Function(P player) onCreated;

  SessionCallPlayerSlot({
    required this.readShared,
    required this.writeShared,
    required this.ownership,
    required this.create,
    required this.pause,
    required this.dispose,
    required this.isAlive,
    required this.onCreated,
  });

  P? _player;
  String? _playerId;

  /// This slot's player for [id], while it still holds the app's player.
  P? own(String id) {
    final player = _player;
    return player != null && _owns(player, id) && _playerId == id
        ? player
        : null;
  }

  bool _owns(P player, String id) =>
      identical(readShared(), player) && ownership.value == id;

  /// Starts a player for the recording [id]: the previous shared player is
  /// stopped, this one takes the app's slot, [download] fetches the file and
  /// [setSource] loads it. A load the viewer has moved on from, or closed
  /// over, releases only its own player.
  Future<void> load<F>(
    String id, {
    required Future<F> Function() download,
    required Future<void> Function(P player, F file) setSource,
  }) async {
    if (!isAlive()) return;
    final previous = readShared();
    if (previous != null) {
      // silent-ok: a player on its way out; nothing plays from it again.
      unawaited(pause(previous).catchError((_) {}));
      unawaited(dispose(previous).catchError((_) {}));
    }
    final player = create();
    _player = player;
    _playerId = id;
    writeShared(player);
    ownership.value = id;
    onCreated(player);
    final F file;
    try {
      file = await download();
    } catch (_) {
      _releaseInstance(player, id);
      rethrow;
    }
    if (!isAlive() || !_owns(player, id)) {
      _releaseInstance(player, id);
      return;
    }
    try {
      await setSource(player, file);
    } catch (_) {
      // A player that could not load is given back, so the next press loads
      // again instead of playing nothing.
      _releaseInstance(player, id);
      rethrow;
    }
  }

  /// Gives back the player this slot holds now (the viewer closing).
  void release() {
    final player = _player;
    final id = _playerId;
    if (player != null && id != null) _releaseInstance(player, id);
  }

  /// Releases [player], started for [id]: the app's slot is cleared only if
  /// it still holds that very instance under that id, and the instance is
  /// paused and disposed; any other player is left alone.
  void _releaseInstance(P player, String id) {
    if (_owns(player, id)) {
      writeShared(null);
      ownership.value = null;
    }
    if (identical(_player, player)) {
      _player = null;
      _playerId = null;
    }
    // silent-ok: a player on its way out; nothing plays from it again.
    unawaited(pause(player).catchError((_) {}));
    unawaited(dispose(player).catchError((_) {}));
  }
}
