import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_use_case.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../sentry_capture_harness.dart';
import 'fake_tts_engine.dart';
import 'tts_test_harness.dart';

/// CLIENT-F23: the level a device-engine error reaches Sentry with.
///
/// A device voice that fails before speaking (Edge's Microsoft Online voices
/// report `synthesis-failed`; a browser's autoplay policy reports
/// `not-allowed`) is handled: the utterance settles as failed and a subscribed
/// learner is rescued by backend speech (tts_device_failure_test.dart). There
/// is nothing to fix in code, so per error-handling.instructions.md it is a
/// warning, not an error. Any other engine message is unexpected and stays an
/// error; an interruption we caused is not reported at all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('tts_error_level');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  final harness = SentryCaptureHarness();
  late FakeTtsEngine engine;

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {
        'CHOREO_API': 'https://choreo.test',
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    );
    await GetStorage.init('env_override');
    await GetStorage.init('phonetic_transcription_v2');
  });

  setUp(() async {
    ErrorHandler.resetReportedOnceKeysForTest();
    await harness.init();
    DosageAudioBuffer.debugResetAccounts();
    MatrixState.pangeaController = PlayablePangeaController();
    engine = FakeTtsEngine(onSpeak: FakeSpeakBehavior.errorBeforeStart)
      ..install();
    TtsController.deviceStartTimeout = const Duration(milliseconds: 60);
    TtsController.stopSettleTimeout = const Duration(milliseconds: 60);
  });

  tearDown(() async {
    await TtsController.forceStop();
    engine.uninstall();
    TtsController.deviceStartTimeout = const Duration(seconds: 3);
    TtsController.stopSettleTimeout = const Duration(milliseconds: 300);
    await harness.close();
  });

  Future<void> speak() => TtsController.tryToSpeak(
    'hola',
    langCode: 'es',
    useCase: TtsUseCase.words,
    allowChoreoPlay: false,
    listening: SpyProbe(),
    exposure: const ListeningExposureDeclaration.exempt('tts unit test'),
  ).timeout(const Duration(seconds: 5));

  for (final message in ['synthesis-failed', 'not-allowed']) {
    test('a device voice failing with $message is a warning', () async {
      engine.errorMessage = message;
      final event = await harness.capture(() => speak());
      expect(event.level, SentryLevel.warning);
    });
  }

  test('an unexpected engine error is still an error', () async {
    engine.errorMessage = 'audio-hardware';
    final event = await harness.capture(() => speak());
    expect(event.level, SentryLevel.error);
  });

  test('an interruption is not reported', () async {
    engine.errorMessage = 'interrupted';
    await harness.expectNoReport(speak);
  });
}
