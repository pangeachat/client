import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The page (web/index.html) and the app (open_in_app_bar_height_web.dart)
/// agree on the bar's element id by convention only, and the app's half
/// compiles only for the web. A rename on one side would put the app back
/// under the bar with every other test still passing (#10373).
void main() {
  test('the app looks for the bar under the id the page gives it', () {
    final page = File('web/index.html').readAsStringSync();
    final app = File(
      'lib/widgets/open_in_app_bar_inset/open_in_app_bar_height_web.dart',
    ).readAsStringSync();

    final pageId = RegExp(r"bar\.id = '([^']+)'").firstMatch(page)?.group(1);
    final appId = RegExp(r"_barId = '([^']+)'").firstMatch(app)?.group(1);

    expect(pageId, isNotNull);
    expect(appId, pageId);
  });
}
