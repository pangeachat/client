import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../sentry_capture_harness.dart';

/// A local store whose only content is [pending], the languages with uses
/// still on the device.
class _FakeDataService implements AnalyticsDataService {
  _FakeDataService(this.pending);

  final Set<String> pending;

  @override
  Future<Set<String>> getLocalUseLanguages() async => pending;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A learner who has not chosen a language to learn.
class _NoL2PangeaController implements PangeaController {
  @override
  final UserController userController = _NoL2UserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoL2UserController implements UserController {
  @override
  LanguageModel? get userL2 => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// CLIENT-F6V: signing out during onboarding, before a language to learn was
/// chosen, saved analytics first and reported "No L2 language set" although
/// there was nothing to save.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SentryCaptureHarness sentry;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
    MatrixState.pangeaController = _NoL2PangeaController();
  });

  tearDown(() => sentry.close());

  AnalyticsUpdateService service(Set<String> pending) => AnalyticsUpdateService(
    _FakeDataService(pending),
    tracker: DosageEngagementTracker(),
    audioBuffer: DosageAudioBuffer(),
    connectionStatus: ValueNotifier(ConnectionStatus.connected),
  );

  test('no language and nothing recorded sends and reports nothing', () async {
    await sentry.expectNoReport(
      () => service(
        const {},
      ).sendLocalAnalyticsToAnalyticsRoom(checkCourseProgress: false),
    );
  });

  test('no language with uses left on the device is still reported', () async {
    final event = await sentry.capture(
      () => service(const {
        'es',
      }).sendLocalAnalyticsToAnalyticsRoom(checkCourseProgress: false),
    );
    expect(event.throwable, 'No L2 language set for user');
  });
}
