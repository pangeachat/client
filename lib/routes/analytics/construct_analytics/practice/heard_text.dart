import 'package:diacritic/diacritic.dart';

/// The words of a message as a learner hears them, to tell whether another
/// word or expression was among them.
///
/// The tokenizer does not split text the same way every time: "por qué" is one
/// token in one message and two in another, and so are "ice cream" and
/// "不知道". So the words are joined into one string that remembers where each
/// one starts and ends, and a word is heard when it fills the space between
/// two of those places.
///
/// It leans toward "heard": holding back a word that was not said only costs a
/// wrong choice, while offering one that was said marks a right answer wrong.
class HeardText {
  final String _letters;
  final Set<int> _wordEdges;

  HeardText._(this._letters, this._wordEdges);

  factory HeardText(Iterable<String> texts) {
    final letters = StringBuffer();
    final edges = {0};
    for (final word in texts.expand(_words)) {
      letters.write(word);
      edges.add(letters.length);
    }
    return HeardText._(letters.toString(), edges);
  }

  /// Arabic and Hebrew vowel signs, which most text leaves out, and the
  /// Arabic stroke that only stretches a word.
  static final _optionalSigns = RegExp(
    r'[\u0591-\u05bd\u05bf\u05c1\u05c2\u05c4\u05c5\u05c7'
    r'\u0640\u064b-\u0652\u0670]',
  );
  static final _betweenWords = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  /// Scripts written without spaces, where a word can sit anywhere inside a
  /// longer one with nothing to mark it.
  static final _unspacedScript = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}'
    r'\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}]',
    unicode: true,
  );

  /// Letters often written as another one that [removeDiacritics] leaves alone:
  /// Greek vowels with a stress mark, Russian ё and the Arabic alifs.
  static const _letterVariants = {
    'ά': 'α',
    'έ': 'ε',
    'ή': 'η',
    'ί': 'ι',
    'ό': 'ο',
    'ύ': 'υ',
    'ώ': 'ω',
    'ё': 'е',
    'أ': 'ا',
    'إ': 'ا',
    'آ': 'ا',
    'ٱ': 'ا',
  };

  /// The words of [text] without case, accents, apostrophes, hyphens or
  /// punctuation. Accents go because many change only the spelling ("que" and
  /// "qué", "tu" and "tú").
  static Iterable<String> _words(String text) =>
      removeDiacritics(text.toLowerCase())
          .replaceAll(_optionalSigns, '')
          .split('')
          .map((c) => _letterVariants[c] ?? c)
          .join()
          .split(_betweenWords)
          .where((word) => word.isNotEmpty);

  /// Whether [text] can be heard in these words. Text with no letters or
  /// digits counts as heard, since nobody could tell that it was not.
  bool contains(String text) {
    final heard = _words(text).join();
    if (heard.isEmpty) return true;
    final anywhere = _unspacedScript.hasMatch(heard);
    for (
      var start = _letters.indexOf(heard);
      start != -1;
      start = _letters.indexOf(heard, start + 1)
    ) {
      if (anywhere ||
          (_wordEdges.contains(start) &&
              _wordEdges.contains(start + heard.length))) {
        return true;
      }
    }
    return false;
  }
}
