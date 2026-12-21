import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:universal_html/html.dart' as html;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

abstract class PlatformInfos {
  static bool get isWeb => kIsWeb;
  static bool get isLinux => !kIsWeb && Platform.isLinux;
  // #Pangea
  // static bool get isWindows => !kIsWeb && Platform.isWindows;
  // Detect BOTH native Windows (dart:io) and web-on-Windows (navigator); the
  // web-only check alone left native Windows undetected (e.g. dosage spans
  // reported an `unknown` platform).
  static bool get isWindows =>
      (!kIsWeb && Platform.isWindows) || getOperatingSystem() == 'Windows';
  // Pangea#
  static bool get isMacOS => !kIsWeb && Platform.isMacOS;
  static bool get isIOS => !kIsWeb && Platform.isIOS;
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  static bool get isCupertinoStyle => isIOS || isMacOS;

  static bool get isMobile => isAndroid || isIOS;

  /// Whether the device runs a phone or tablet system (iOS or Android),
  /// in the app or in a browser: on web, Flutter reads the system from the
  /// browser. Unlike [isMobile], this is true for a phone's browser.
  static bool get isPhoneOrTabletSystem =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  /// For desktops which don't support ChachedNetworkImage yet
  static bool get isBetaDesktop => isWindows || isLinux;

  static bool get isDesktop => isLinux || isWindows || isMacOS;

  static bool get usesTouchscreen => !isMobile;

  static bool get supportsVideoPlayer =>
      // #Pangea
      // !PlatformInfos.isWindows && !PlatformInfos.isLinux;
      !PlatformInfos.isLinux;
  // Pangea#

  /// Web could also record in theory but currently only wav which is too large
  /// #Pangea
  // static bool get platformCanRecord => (isMobile || isMacOS);
  static bool get platformCanRecord => (isMobile || isMacOS || isWeb);
  // Pangea#

  static String get clientName =>
      '${AppSettings.applicationName.value} ${isWeb ? 'web' : Platform.operatingSystem}${kReleaseMode ? '' : 'Debug'}';

  static Future<String> getVersion() async {
    var version = kIsWeb ? 'Web' : 'Unknown';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'reason': 'package_info'});
    }
    return version;
  }

  // #Pangea
  static String? getOperatingSystem() {
    if (!kIsWeb) return null;
    final String platform = html.window.navigator.platform?.toLowerCase() ?? '';

    if (platform.contains('mac')) {
      return 'macOS';
    } else if (platform.contains('win')) {
      return 'Windows';
    } else if (platform.contains('linux')) {
      return 'Linux';
    }
    return null;
  }

  // Pangea#
}
