import 'package:opus_codec/opus_codec.dart' as opus_flutter;
import 'package:opus_codec_dart/opus_codec_dart.dart';

Future<void>? _loading;

/// Runs [work] with libopus loaded from the plugin's WebAssembly build. The
/// web has no isolate to spare, so [work] yields to the event loop between
/// chunks and the page keeps responding. A failed load is tried again next
/// time.
Future<T> runWithOpus<T>(
  Future<T> Function(Future<void> Function() yieldNow) work,
) async {
  try {
    await (_loading ??= opus_flutter.load().then(initOpus));
  } catch (_) {
    _loading = null;
    rethrow;
  }
  return work(() => Future<void>.delayed(Duration.zero));
}
