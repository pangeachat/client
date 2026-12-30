import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';

import 'package:fluffychat/routes/chat/calls/call_leave_guard_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/routes/chat/calls/call_leave_guard_web.dart';

/// Reloads the web app once when a part of it fails to load (CLIENT-B2J).
///
/// The web build is split into `main.dart.js_N.part.js` files, mostly the
/// interface text of each language. Their names do not change between builds,
/// so when a browser runs a `main.dart.js` it kept from before a deploy, the
/// part it asks for is the new build's and is refused. At startup that leaves
/// a blank page, because nothing is drawn until the interface text loads. A
/// reload checks `main.dart.js` with the server and gets a matching set.
///
/// Off the web, parts ship inside the app and this does nothing.
class DeferredPartReload {
  DeferredPartReload({
    this.isWeb = kIsWeb,
    this.build = Environment.buildCommitSha,
    this.wouldLoseSomething = reloadWouldLoseSomething,
    this.sessionStorage = _browserSessionStorage,
    this.reloadPage = _browserReload,
  });

  /// Replaced in tests.
  static DeferredPartReload instance = DeferredPartReload();

  static const String markerPrefix = 'pangea-deferred-part-reload-';

  final bool isWeb;

  /// The commit the running code was built from.
  final String build;
  final bool Function() wouldLoseSomething;
  final Map<String, String> Function() sessionStorage;
  final void Function() reloadPage;

  bool _reloading = false;

  /// Reloads the page if [error] is a part that failed to load, and returns
  /// whether it did. On false the caller reports [error] as usual.
  bool handle(Object error) {
    if (!isWeb || error is! DeferredLoadException) return false;
    // A second part can fail before the browser has left the page.
    if (_reloading) return true;
    try {
      if (wouldLoseSomething()) return false;
      // One reload per build per tab, so a part that is really missing cannot
      // loop. Keyed by build because a tab restored days later can be running
      // another old build, which is owed its own reload.
      final storage = sessionStorage();
      final marker = '$markerPrefix$build';
      if (storage.containsKey(marker)) return false;
      storage[marker] = '1';
      _reloading = true;
      reloadPage();
      return true;
    } catch (_) {
      // silent-ok: without session storage a loop could not be stopped, so
      // there is no reload, and the caller reports [error] itself.
      _reloading = false;
      return false;
    }
  }

  /// Whether a reload now would cost the user something: text they typed, a
  /// call or its unsent audio, or the page itself while the device is offline.
  static bool reloadWouldLoseSomething() =>
      hasTypedText() ||
      callLeaveGuarded ||
      html.window.navigator.onLine == false ||
      ConnectionStatusController.instance.deviceOffline;

  /// Whether any text field on any open page or dialog has text in it, the
  /// chat composer and the signup form included. Read-only fields do not
  /// count: selectable text is one.
  @visibleForTesting
  static bool hasTypedText() {
    var found = false;
    void visit(Element element) {
      if (found) return;
      final widget = element.widget;
      if (widget is EditableText &&
          !widget.readOnly &&
          widget.controller.text.isNotEmpty) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }

  static Map<String, String> _browserSessionStorage() =>
      html.window.sessionStorage;

  static void _browserReload() => html.window.location.reload();
}
