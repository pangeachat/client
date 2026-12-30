import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:in_app_purchase/in_app_purchase.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';

/// Reads the device store's storefront country.
///
/// This is the ONLY place that touches the `in_app_purchase` plugin — isolated
/// so it can be swapped for a minimal platform channel when that dependency is
/// finally removed with the rest of the in-app-purchase teardown.
///
/// Returns the raw store country code (ISO alpha-3 on iOS from StoreKit,
/// alpha-2 on Android from the billing config), or null when it can't be
/// determined (web, no signed-in store account, a plugin error, or a store
/// that does not answer within [lookupTimeLimit]). A null is treated as the
/// conservative tier by [resolvePurchasePresentation].
class StorefrontCountryRepo {
  /// The subscription status waits on this lookup, so a store that never
  /// answers must not hold it up.
  static const Duration lookupTimeLimit = Duration(seconds: 10);

  static Future<String?> resolve() async {
    // `in_app_purchase` has no web implementation; the web app is not a
    // storefront and is handled by the presentation resolver directly.
    if (kIsWeb) return null;
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    return resolveWith(
      platform: defaultTargetPlatform,
      isStoreAvailable: InAppPurchase.instance.isAvailable,
      storeCountryCode: InAppPurchase.instance.countryCode,
    );
  }

  @visibleForTesting
  static Future<String?> resolveWith({
    required TargetPlatform platform,
    required Future<bool> Function() isStoreAvailable,
    required Future<String> Function() storeCountryCode,
    Duration timeLimit = lookupTimeLimit,
  }) async {
    try {
      return await _readCountry(
        platform,
        isStoreAvailable,
        storeCountryCode,
      ).timeoutNamed(timeLimit, 'StorefrontCountryRepo.resolve');
    } on TimeoutException catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'platform': platform.name});
      return null;
    } catch (_) {
      // silent-ok: no store account (StoreKit throws then) or a plugin error;
      // the caller falls back to the conservative tier.
      return null;
    }
  }

  static Future<String?> _readCountry(
    TargetPlatform platform,
    Future<bool> Function() isStoreAvailable,
    Future<String> Function() storeCountryCode,
  ) async {
    // Without Play billing the Android plugin retries countryCode() forever
    // (#9909); isAvailable() makes one connection attempt.
    if (platform == TargetPlatform.android && !await isStoreAvailable()) {
      // silent-ok: no Google account or no Play Store; the country is unknown.
      return null;
    }
    final code = await storeCountryCode();
    return code.isEmpty ? null : code;
  }
}
