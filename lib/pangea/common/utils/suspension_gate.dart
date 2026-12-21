import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:fluffychat/utils/platform_infos.dart';

/// Holds network work while the OS may suspend the app. A request sent then
/// freezes with its deadline until the next wake, and fails at once on it
/// (#9885).
class SuspensionGate with WidgetsBindingObserver {
  SuspensionGate._() {
    _open = ValueNotifier(opensIn(WidgetsBinding.instance.lifecycleState));
    WidgetsBinding.instance.addObserver(this);
  }

  static final SuspensionGate instance = SuspensionGate._();

  late final ValueNotifier<bool> _open;

  /// Whether network work may start now.
  ValueListenable<bool> get open => _open;

  /// Times the gate has closed, so work can tell whether a closing cut it off.
  int _closings = 0;

  /// [_closings], for work that cannot be repeated through [run] but must
  /// still tell a failure that a closing caused from one it did not.
  int get closings => _closings;

  Completer<void>? _opening;

  /// Whether the gate is open in a state, by this platform's rule. Replaced in
  /// tests, which run on a computer.
  bool Function(AppLifecycleState? state) opensIn = _opensOnThisPlatform;

  /// Completes at once while the gate is open, else when it next opens.
  Future<void> untilOpen() {
    if (_open.value) return Future.value();
    return (_opening ??= Completer<void>()).future;
  }

  /// Runs [work] once the gate is open, and again whenever the gate closed
  /// while it ran and [cutOff] says its result is a failure that closing
  /// caused.
  Future<T> run<T>(
    Future<T> Function() work, {
    required bool Function(T result) cutOff,
  }) async {
    while (true) {
      await untilOpen();
      final closings = _closings;
      final result = await work();
      // silent-ok: the closing cut this attempt off, so it runs again once
      // the gate reopens; its failure says nothing about the network.
      if (_closings == closings || !cutOff(result)) return result;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _setOpen(opensIn(state));

  void _setOpen(bool open) {
    if (open == _open.value) return;
    if (open) {
      _opening?.complete();
      _opening = null;
    } else {
      _closings++;
    }
    _open.value = open;
  }

  @visibleForTesting
  void resetForTest() {
    opensIn = _opensOnThisPlatform;
    _setOpen(true);
  }

  static bool _opensOnThisPlatform(AppLifecycleState? state) => isOpenIn(
    state,
    iOS: PlatformInfos.isIOS,
    android: PlatformInfos.isAndroid,
  );

  /// Whether the gate is open in [state]. iOS can suspend an app as soon as it
  /// leaves `resumed`: requests failed on wake with the app out of the
  /// foreground and the state at `inactive` (CLIENT-EE8, CLIENT-ENB). Android
  /// suspends only a stopped app. The web and computers keep a background app
  /// running.
  static bool isOpenIn(
    AppLifecycleState? state, {
    required bool iOS,
    required bool android,
  }) => switch (state) {
    null || AppLifecycleState.resumed => true,
    AppLifecycleState.inactive => !iOS,
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => !iOS && !android,
  };
}
