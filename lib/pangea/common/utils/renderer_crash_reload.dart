import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/pangea/common/utils/deferred_part_reload.dart';

/// Reloads the web app when its drawing engine crashes (CLIENT-FCJ, #9286).
///
/// CanvasKit runs in one block of memory for the life of the page. Once it
/// aborts, usually because that memory is full, nothing can be drawn again:
/// the page keeps its last picture and every frame throws. Only a reload
/// gives it a new block.
///
/// Off the web there is no CanvasKit and this does nothing.
class RendererCrashReload {
  RendererCrashReload({
    this.isWeb = kIsWeb,
    this.wouldLoseSomething = DeferredPartReload.reloadWouldLoseSomething,
    this.sessionStorage = _browserSessionStorage,
    this.reloadPage = _browserReload,
    this.now = DateTime.now,
  });

  /// Replaced in tests.
  static RendererCrashReload instance = RendererCrashReload();

  static const String marker = 'pangea-renderer-crash-reload';

  /// The shortest time between two reloads of a tab, so a page that crashes
  /// as it opens cannot loop. A leak takes hours to crash a page, so a tab
  /// left open for days still gets a reload each time.
  static const Duration minInterval = Duration(minutes: 10);

  /// How long the page stays after the crash, so its report can leave first.
  static const Duration reportGrace = Duration(seconds: 2);

  final bool isWeb;
  final bool Function() wouldLoseSomething;
  final Map<String, String> Function() sessionStorage;
  final void Function() reloadPage;
  final DateTime Function() now;

  bool _pending = false;

  /// Whether [error] is CanvasKit crashing. The browser throws a
  /// `RuntimeError` for a WebAssembly crash, worded differently by each
  /// browser, and other WebAssembly code in the app throws it too, so the
  /// stack has to name CanvasKit.
  @visibleForTesting
  static bool isRendererCrash(Object error, StackTrace? stack) =>
      error.toString().startsWith('RuntimeError') &&
      stack.toString().contains('canvaskit');

  /// Reloads the page shortly if [error] is the renderer crashing, unless a
  /// reload would lose something the user has.
  void handle(Object error, StackTrace? stack) {
    if (!isWeb || _pending || !isRendererCrash(error, stack)) return;
    if (!_mayReload()) return;
    _pending = true;
    Timer(reportGrace, () {
      _pending = false;
      // Asked again: the user can have started typing since.
      if (!_mayReload() || !_markReload()) return;
      _pending = true;
      reloadPage();
    });
  }

  bool _mayReload() {
    try {
      if (wouldLoseSomething()) return false;
      final last = int.tryParse(sessionStorage()[marker] ?? '');
      return last == null ||
          now().millisecondsSinceEpoch - last >= minInterval.inMilliseconds;
    } catch (_) {
      // silent-ok: without session storage a loop could not be stopped, so
      // there is no reload. The crash itself is reported by the caller.
      return false;
    }
  }

  bool _markReload() {
    try {
      sessionStorage()[marker] = '${now().millisecondsSinceEpoch}';
      return true;
    } catch (_) {
      // silent-ok: as in [_mayReload], no storage means no reload.
      return false;
    }
  }

  static Map<String, String> _browserSessionStorage() =>
      html.window.sessionStorage;

  static void _browserReload() => html.window.location.reload();
}
