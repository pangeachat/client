/// Makes request bodies, responses and event content safe to put on a Sentry
/// report.
///
/// A report carries ids, codes and counts, never what a learner wrote or said
/// (sentry.instructions.md, Capture conventions). The bodies the app sends
/// hold exactly that: `full_text` on writing assistance, tokenize and
/// language detection, TTS tokens, lemmas, transcripts. They reached Sentry
/// whole until #10191.
///
/// The rule is an allowlist, not a list of text keys to remove: a string is
/// kept only under a key in [safeStringKeys], and every other string is
/// replaced by its length. A new field that carries learner text is therefore
/// redacted without anyone having to remember to add it here; a new field
/// that is safe and useful costs one line. Booleans, numbers and nulls are
/// kept as is, and maps and lists keep their shape.
abstract final class ReportData {
  /// Keys whose string values are language codes, ids, enum names or similar
  /// labels, never free text.
  static const Set<String> safeStringKeys = {
    // Language codes.
    'user_l1',
    'user_l2',
    'lang_code',
    'lang',
    'l1',
    'l2',
    'sender_l1',
    'sender_l2',
    'lemma_lang',
    'target_language',
    'language_pair',
    // Ids.
    'user_id',
    'activity_id',
    'room_id',
    'event_id',
    'sender',
    // Labels from a fixed set.
    'type',
    'msgtype',
    'version',
    'encoding',
    'pos',
    'part_of_speech',
    'proficiency_level',
    'service',
  };

  /// [data] with every string not under a [safeStringKeys] key replaced by
  /// `<redacted, N chars>`.
  static Map<String, dynamic> scrub(Map<dynamic, dynamic> data) => {
    for (final entry in data.entries)
      '${entry.key}': _scrubValue(entry.value, key: '${entry.key}'),
  };

  static Object? _scrubValue(Object? value, {String? key}) {
    if (value == null || value is bool || value is num) return value;
    if (value is String) {
      return safeStringKeys.contains(key) ? value : redact(value);
    }
    if (value is Map) return scrub(value);
    // A list's items are vouched for by the key that holds the list, so a
    // list of language codes stays readable and a list of words does not.
    if (value is Iterable) {
      return [for (final item in value) _scrubValue(item, key: key)];
    }
    // silent-ok: an object that is not plain JSON is reported by type only;
    // its fields are unknown, so none of them is trusted.
    return '<${value.runtimeType}>';
  }

  /// The placeholder for a removed string, keeping its length, which is
  /// often what a failure turns on (an empty or very long message).
  static String redact(String text) => '<redacted, ${text.length} chars>';
}
