import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Covers #10116: an error must reach Sentry when the app's licences cannot be
/// read. With `reportPackages` on, the SDK reads them all before it sends the
/// first error, and Flutter's licence stream never closes if the NOTICES asset
/// fails to load.
///
/// Runs the real `SentryFlutter.init`, not `SentryCaptureHarness`, which strips
/// the enricher that does the reading.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<LicenseEntry> unreadableLicenses;

  setUp(() {
    dotenv.testLoad(mergeWith: <String, String>{});
    unreadableLicenses = StreamController<LicenseEntry>();
    LicenseRegistry.addLicense(() => unreadableLicenses.stream);
  });

  tearDown(() async {
    await Sentry.close();
    LicenseRegistry.reset();
  });

  test('an error is reported when the licences never finish loading', () async {
    final reported = Completer<SentryEvent>();
    await SentryFlutter.init((options) {
      ErrorHandler.configureSentry(options, 'staging');
      options.dsn = 'https://public@sentry.invalid/1';
      // No native SDK in a unit test.
      options.autoInitializeNativeSdk = false;
      options.beforeSend = (event, hint) {
        if (!reported.isCompleted) reported.complete(event);
        // Dropped: nothing should leave the test.
        return null;
      };
    });

    final error = Exception('the original error');
    unawaited(Sentry.captureException(error));

    final event = await reported.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => fail('the error never reached Sentry'),
    );
    expect(event.throwable, error);
    expect(unreadableLicenses.hasListener, isFalse);
  });
}
