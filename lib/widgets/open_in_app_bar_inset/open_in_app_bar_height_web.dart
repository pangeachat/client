import 'dart:js_interop';

import 'package:flutter/foundation.dart';

/// The id web/index.html gives the bar.
const String _barId = 'pangea-app-bar';

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external _Element? getElementById(String id);
}

extension type _Element(JSObject _) implements JSObject {
  external _Rect getBoundingClientRect();
}

extension type _Rect(JSObject _) implements JSObject {
  external double get height;
}

@JS('ResizeObserver')
extension type _ResizeObserver._(JSObject _) implements JSObject {
  external factory _ResizeObserver(JSFunction callback);
  external void observe(_Element target);
}

/// The height of the page's "Open in app" bar in logical pixels, and 0 once
/// the learner has closed it or where the page shows none.
///
/// The page adds the bar while it loads, before the engine starts, so a bar
/// missing here is a bar the page chose not to show. A ResizeObserver follows
/// it from then on: it reports a new height when the bar's text wraps, and
/// 0 when the page removes the bar.
final ValueListenable<double> openInAppBarHeight = _watchBar();

ValueListenable<double> _watchBar() {
  final height = ValueNotifier<double>(0);
  final bar = _document.getElementById(_barId);
  if (bar == null) return height;
  height.value = bar.getBoundingClientRect().height;
  _ResizeObserver(
    (() => height.value = bar.getBoundingClientRect().height).toJS,
  ).observe(bar);
  return height;
}
