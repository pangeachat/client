import 'dart:math';
import 'dart:typed_data';

/// Changes made to previous choreo step's text
/// Remove substring of length 'length', starting at position 'offset'
/// Then add String 'insert' at that position
class ChoreoEditModel {
  final int offset;
  final int length;
  final String insert;

  /// Normal constructor created from preexisting ChoreoEdit values
  const ChoreoEditModel({this.offset = 0, this.length = 0, this.insert = ""});

  /// Constructor that determines and saves
  /// edits differentiating originalText and editedText
  factory ChoreoEditModel.fromText({
    required String originalText,
    required String editedText,
  }) {
    if (originalText == editedText) {
      // No changes, return empty edit
      return const ChoreoEditModel();
    }

    final offset = _firstDifference(originalText, editedText);
    final length =
        _lastDifference(originalText, editedText, offset) + 1 - offset;
    final insert = _insertion(originalText, editedText, offset, length);
    return ChoreoEditModel(offset: offset, length: length, insert: insert);
  }

  factory ChoreoEditModel.fromJson(Map<String, dynamic> json) {
    return ChoreoEditModel(
      offset: json[_offsetKey],
      length: json[_lengthKey],
      insert: json[_insertKey],
    );
  }

  static const _offsetKey = "offst_v2";
  static const _lengthKey = "lngth_v2";
  static const _insertKey = "insrt_v2";

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{};
    data[_offsetKey] = offset;
    data[_lengthKey] = length;
    data[_insertKey] = insert;
    return data;
  }

  /// Find index of first character where strings differ
  static int _firstDifference(String originalText, String editedText) {
    var i = 0;
    final minLength = min(originalText.length, editedText.length);
    while (i < minLength && originalText[i] == editedText[i]) {
      i++;
    }
    return i;
  }

  /// Starting at the end of both text versions,
  /// traverse backward until a non-matching char is found
  static int _lastDifference(
    String originalText,
    String editedText,
    int offset,
  ) {
    var i = originalText.length - 1;
    var j = editedText.length - 1;
    while (min(i, j) >= offset && originalText[i] == editedText[j]) {
      i--;
      j--;
    }
    return i;
  }

  /// Length of inserted text is the length of deleted text,
  /// plus the difference in string length
  /// If dif is -x and length of deleted text is x,
  /// inserted text is empty string
  static String _insertion(
    String originalText,
    String editedText,
    int offset,
    int length,
  ) {
    final insertLength = length + (editedText.length - originalText.length);
    return editedText.substring(offset, offset + insertLength);
  }

  /// Given the original string, use offset, length, and insert
  /// to find the edited version of the string
  String editedText(String originalText) {
    return originalText.replaceRange(offset, offset + length, insert);
  }

  bool appliesTo(String text) =>
      offset >= 0 && length >= 0 && offset + length <= text.length;

  /// The most work [changesTo] does, which grows with the square of the text:
  /// about 4,000 characters changed into 4,000 others.
  static const _maxCompared = 16000000;

  /// The separate changes this edit makes to [text], in order. Fixes applied
  /// together share one edit, which runs from the first of them to the last.
  /// An edit too long to compare counts as one change.
  List<ChoreoEditModel> changesTo(String text) {
    if (length * insert.length > _maxCompared) return [this];

    final removed = text.substring(offset, offset + length);
    // At [i][j], the most characters that [removed] from i and [insert] from j
    // have in common, in the same order.
    final common = List.generate(
      removed.length + 1,
      (_) => Uint16List(insert.length + 1),
    );
    for (var i = removed.length - 1; i >= 0; i--) {
      for (var j = insert.length - 1; j >= 0; j--) {
        common[i][j] = removed.codeUnitAt(i) == insert.codeUnitAt(j)
            ? common[i + 1][j + 1] + 1
            : max(common[i + 1][j], common[i][j + 1]);
      }
    }

    final changes = <ChoreoEditModel>[];
    var i = 0;
    var j = 0;
    while (i < removed.length || j < insert.length) {
      final start = i;
      final insertStart = j;
      // On to the next character both have, or to the end of each.
      while (common[i][j] > 0 &&
          removed.codeUnitAt(i) != insert.codeUnitAt(j)) {
        if (common[i + 1][j] == common[i][j]) {
          i++;
        } else {
          j++;
        }
      }
      if (common[i][j] == 0) {
        i = removed.length;
        j = insert.length;
      }
      if (i > start || j > insertStart) {
        changes.add(
          ChoreoEditModel(
            offset: offset + start,
            length: i - start,
            insert: insert.substring(insertStart, j),
          ),
        );
      }
      i++;
      j++;
    }
    return changes;
  }
}
