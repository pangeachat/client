import 'dart:ui' show TextRange;

import 'package:characters/characters.dart';

import 'package:fluffychat/routes/chat/choreographer/choreo_edit_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';

/// Who supplied each character of the message that was sent.
extension ChoreoRecordSuppliersExtension on ChoreoRecordModel {
  /// For each grapheme cluster of [sentText], as a match counts, the last step
  /// whose correction supplied it, or null where the learner wrote it.
  List<ChoreoRecordStepModel?> suppliersOf(String sentText) {
    var text = originalText;
    // The text before the latest change. Corrections applied together put their
    // whole change on the first one's step.
    var before = text;
    // One for each UTF-16 unit, as edits count.
    var suppliers = List<ChoreoRecordStepModel?>.filled(text.length, null);

    for (final step in choreoSteps) {
      final edit = step.edits ?? const ChoreoEditModel();
      if (!edit.appliesTo(text)) break;
      final edited = edit.editedText(text);
      if (edited != text) {
        suppliers = _suppliersAfter(edit, text, suppliers);
        before = text;
        text = edited;
      }
      for (final range in _suppliedBy(step, before: before, text: text)) {
        suppliers.fillRange(range.start, range.end, step);
      }
    }

    // Words typed after the last step, which records lacked before #9877.
    final rest = ChoreoEditModel.fromText(
      originalText: text,
      editedText: sentText,
    );
    suppliers = _suppliersAfter(rest, text, suppliers);

    final perCharacter = <ChoreoRecordStepModel?>[];
    var start = 0;
    for (final character in sentText.characters) {
      perCharacter.add(suppliers[start]);
      start += character.length;
    }
    return perCharacter;
  }

  /// [suppliers] of [text] once [edit] is made to it. Letters replaced one for
  /// one, as an automatic fix does, keep theirs. Anything else [edit] puts in
  /// has none.
  static List<ChoreoRecordStepModel?> _suppliersAfter(
    ChoreoEditModel edit,
    String text,
    List<ChoreoRecordStepModel?> suppliers,
  ) {
    final start = edit.offset;
    final end = start + edit.length;
    final removed = _letter.allMatches(text.substring(start, end)).toList();
    final letters = _letter.allMatches(edit.insert).toList();
    final inserted = List<ChoreoRecordStepModel?>.filled(
      edit.insert.length,
      null,
    );
    if (letters.length == removed.length) {
      for (final (i, letter) in letters.indexed) {
        inserted.fillRange(
          letter.start,
          letter.end,
          suppliers
              .getRange(start + removed[i].start, start + removed[i].end)
              .nonNulls
              .firstOrNull,
        );
      }
    }
    return [...suppliers.take(start), ...inserted, ...suppliers.skip(end)];
  }

  /// The parts of [text] that [step]'s correction supplied: all of an accepted
  /// one, but only the letters an automatic one changed from [before], since it
  /// can carry the learner's own words around them.
  static List<TextRange> _suppliedBy(
    ChoreoRecordStepModel step, {
    required String before,
    required String text,
  }) {
    final correction = step.acceptedOrIgnoredMatch;
    final choice = correction?.match.selectedChoice?.value ?? '';
    if (correction == null ||
        correction.status.isOpen ||
        choice.isEmpty ||
        correction.match.offset < 0) {
      return const [];
    }

    final start = text.characters
        .take(correction.match.offset)
        .toString()
        .length;
    // Not where the match says, as in a record rebuilt from an old event.
    if (!text.startsWith(choice, start)) return const [];

    final whole = TextRange(start: start, end: start + choice.length);
    if (correction.status == PangeaMatchStatusEnum.accepted) return [whole];

    final lettersBefore = _letter.allMatches(before).toList();
    final letters = _letter.allMatches(text).toList();
    // They do not pair up, as when "oe" became "œ".
    if (letters.length != lettersBefore.length) return [whole];
    return [
      for (final (i, letter) in letters.indexed)
        if (letter[0] != lettersBefore[i][0] &&
            letter.start < whole.end &&
            letter.end > whole.start)
          TextRange(start: letter.start, end: letter.end),
    ];
  }

  /// A letter or digit, with the accents and punctuation against it.
  static final _letter = RegExp(
    r'[^\p{L}\p{N}\s]*[\p{L}\p{N}][^\p{L}\p{N}\s]*',
    unicode: true,
  );
}
