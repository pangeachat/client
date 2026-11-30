import 'dart:collection';
import 'dart:convert';

/// How many times each error has reached the app's global error sinks this
/// session, so an error that repeats — a renderer failure thrown on every
/// frame — is reported at its 1st, 10th, 100th, … occurrence rather than
/// every time (#9887).
class RepeatedErrorCounter {
  /// Distinct errors remembered at once. The least recently seen one is
  /// forgotten first; if it comes back, it counts from one again.
  static const int maxEntries = 100;

  /// Frames from the top of the stack that tell two errors apart. One frame
  /// is not enough: an error the SDK throws, such as `Bad state: No element`
  /// from `List.first`, has the same top frame whichever code called it.
  static const int signatureFrames = 5;

  /// A frame line of a V8 trace (Chrome, Edge), which begins with the error's
  /// own text rather than a frame.
  static final RegExp _v8Frame = RegExp(r'^[ \t]+at ', multiLine: true);

  final LinkedHashMap<_ErrorSignature, int> _occurrences = LinkedHashMap();

  /// Records an occurrence of [error] thrown at [stack], and returns how many
  /// times that error has occurred this session, this one included.
  int record(Object error, StackTrace? stack) {
    final signature = _ErrorSignature(
      type: error.runtimeType,
      message: error.toString(),
      topFrames: _topFramesOf(stack),
    );
    // Removed and added back, so the least recently seen error is the first
    // key and the one forgotten.
    final occurrences = (_occurrences.remove(signature) ?? 0) + 1;
    _occurrences[signature] = occurrences;
    if (_occurrences.length > maxEntries) {
      _occurrences.remove(_occurrences.keys.first);
    }
    return occurrences;
  }

  void clear() => _occurrences.clear();

  /// Whether an error's [occurrences]th occurrence is reported: the first,
  /// then each power of ten.
  static bool isReported(int occurrences) {
    if (occurrences < 1) return false;
    var rest = occurrences;
    while (rest % 10 == 0) {
      rest ~/= 10;
    }
    return rest == 1;
  }

  /// The first [signatureFrames] frames of [stack]. A V8 trace starts with
  /// the error's text, which can span lines, so its frames start at the first
  /// line that begins with `at`.
  static String _topFramesOf(StackTrace? stack) {
    final trace = stack?.toString() ?? '';
    final firstV8Frame = trace.indexOf(_v8Frame);
    return LineSplitter.split(trace, firstV8Frame == -1 ? 0 : firstV8Frame)
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(signatureFrames)
        .join('\n');
  }
}

/// What makes two occurrences the same error: its type, its message and the
/// top of its stack.
class _ErrorSignature {
  final Type type;
  final String message;
  final String topFrames;

  const _ErrorSignature({
    required this.type,
    required this.message,
    required this.topFrames,
  });

  @override
  bool operator ==(Object other) =>
      other is _ErrorSignature &&
      other.type == type &&
      other.message == message &&
      other.topFrames == topFrames;

  @override
  int get hashCode => Object.hash(type, message, topFrames);
}
