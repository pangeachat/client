import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/utils/platform_infos.dart';

/// #9791 — Return adds a new line on phones and tablets, in the app or a
/// browser; computers send on Enter. The chat reads this to decide.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    test('$platform is a phone or tablet system', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(PlatformInfos.isPhoneOrTabletSystem, isTrue);
    });
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    test('$platform is not', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(PlatformInfos.isPhoneOrTabletSystem, isFalse);
    });
  }
}
