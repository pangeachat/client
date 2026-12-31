import 'dart:js_interop';

@JS('document.visibilityState')
external String get _visibilityState;

@JS('document.hasFocus')
external bool _hasFocus();

/// Whether the learner is looking at the app in this browser: the tab is
/// visible and has focus.
///
/// Read from the document, not from the app lifecycle. On the web the
/// lifecycle starts at resumed without looking at the page, so a tab opened
/// in the background reports resumed until it is first visited, and a window
/// that becomes visible without focus reports resumed too. It also reports
/// inactive while focus is inside an embedded video, which the document still
/// counts as focus on the page (#10327).
bool appIsInFront() => _visibilityState == 'visible' && _hasFocus();
