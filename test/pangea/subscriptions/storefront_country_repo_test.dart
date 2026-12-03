import 'dart:async';

import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/subscription/utils/storefront_country_repo.dart';
import '../sentry_capture_harness.dart';

/// #9909: on an Android device without Play billing (no Google account, no
/// Play Store), the plugin's `countryCode()` never returns, and the
/// subscription status waited on it forever.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> neverAnswers() => Completer<String>().future;

  group('StorefrontCountryRepo.resolveWith', () {
    test(
      'Android without Play billing is unknown, and the country is never asked for',
      () async {
        var askedForCountry = false;
        final country = await StorefrontCountryRepo.resolveWith(
          platform: TargetPlatform.android,
          isStoreAvailable: () async => false,
          storeCountryCode: () {
            askedForCountry = true;
            return neverAnswers();
          },
        );

        expect(country, isNull);
        expect(askedForCountry, isFalse);
      },
    );

    test('Android with Play billing returns the store country', () async {
      final country = await StorefrontCountryRepo.resolveWith(
        platform: TargetPlatform.android,
        isStoreAvailable: () async => true,
        storeCountryCode: () async => 'US',
      );

      expect(country, 'US');
    });

    test(
      'iOS reads the storefront without asking whether payments are available',
      () async {
        var askedAvailability = false;
        final country = await StorefrontCountryRepo.resolveWith(
          platform: TargetPlatform.iOS,
          isStoreAvailable: () async {
            askedAvailability = true;
            return false;
          },
          storeCountryCode: () async => 'USA',
        );

        expect(country, 'USA');
        expect(askedAvailability, isFalse);
      },
    );

    test('an empty store country is unknown', () async {
      final country = await StorefrontCountryRepo.resolveWith(
        platform: TargetPlatform.android,
        isStoreAvailable: () async => true,
        storeCountryCode: () async => '',
      );

      expect(country, isNull);
    });

    test('a store error is unknown', () async {
      final country = await StorefrontCountryRepo.resolveWith(
        platform: TargetPlatform.iOS,
        isStoreAvailable: () async => true,
        storeCountryCode: () async => throw PlatformException(
          code: 'storekit2_failed_to_fetch_country_code',
        ),
      );

      expect(country, isNull);
    });

    test(
      'a country lookup that never answers is unknown after the time limit',
      () {
        for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
          fakeAsync((async) {
            var finished = false;
            String? country = 'not resolved';
            StorefrontCountryRepo.resolveWith(
              platform: platform,
              isStoreAvailable: () async => true,
              storeCountryCode: neverAnswers,
            ).then((value) {
              country = value;
              finished = true;
            });

            async.elapse(
              StorefrontCountryRepo.lookupTimeLimit -
                  const Duration(milliseconds: 1),
            );
            expect(finished, isFalse, reason: '$platform: inside the limit');

            async.elapse(const Duration(milliseconds: 1));
            expect(finished, isTrue, reason: '$platform: at the limit');
            expect(country, isNull);
          });
        }
      },
    );

    test(
      'an Android availability check that never answers is also bounded',
      () {
        fakeAsync((async) {
          var finished = false;
          String? country = 'not resolved';
          StorefrontCountryRepo.resolveWith(
            platform: TargetPlatform.android,
            isStoreAvailable: () => Completer<bool>().future,
            storeCountryCode: () async => 'US',
          ).then((value) {
            country = value;
            finished = true;
          });

          async.elapse(StorefrontCountryRepo.lookupTimeLimit);
          expect(finished, isTrue);
          expect(country, isNull);
        });
      },
    );
  });

  group('StorefrontCountryRepo.resolveWith reporting', () {
    late SentryCaptureHarness sentry;

    setUp(() async {
      sentry = SentryCaptureHarness();
      await sentry.init();
    });

    tearDown(() => sentry.close());

    test('a lookup that runs out of time is reported as a warning', () async {
      final reported = sentry.capture(() {});
      final country = await StorefrontCountryRepo.resolveWith(
        platform: TargetPlatform.iOS,
        isStoreAvailable: () async => true,
        storeCountryCode: neverAnswers,
        timeLimit: const Duration(milliseconds: 10),
      );
      final event = await reported;

      expect(country, isNull);
      expect(event.level, SentryLevel.warning);
      expect(event.throwable, isA<TimeoutException>());
      expect(event.fingerprint, contains('StorefrontCountryRepo.resolve'));
    });

    test('a device without Play billing reports nothing', () async {
      await sentry.expectNoReport(
        () => StorefrontCountryRepo.resolveWith(
          platform: TargetPlatform.android,
          isStoreAvailable: () async => false,
          storeCountryCode: neverAnswers,
        ),
      );
    });

    test('a store with no account reports nothing', () async {
      await sentry.expectNoReport(
        () => StorefrontCountryRepo.resolveWith(
          platform: TargetPlatform.iOS,
          isStoreAvailable: () async => true,
          storeCountryCode: () async => throw PlatformException(
            code: 'storekit2_failed_to_fetch_country_code',
          ),
        ),
      );
    });
  });
}
