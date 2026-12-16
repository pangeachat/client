import 'dart:math';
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
    final message = _ReplayedText(originalText);
    for (final step in choreoSteps) {
      final edit = step.edits ?? const ChoreoEditModel();
      // silent-ok: a stored record can hold an edit that does not fit its text
      // (CLIENT-E42). From there on the message counts as the learner's.
      if (!edit.appliesTo(message.text)) break;
      message
        ..apply(edit, typed: step.acceptedOrIgnoredMatch == null)
        ..credit(step);
    }
    // Words typed after the last step, which records lacked before #9877.
    message.apply(
      ChoreoEditModel.fromText(
        originalText: message.text,
        editedText: sentText,
      ),
      typed: true,
    );
    return message.suppliersByCharacter();
  }
}

/// A message as its record replays it, with the step that supplied each UTF-16
/// unit, as edits count, or null where the learner wrote it.
class _ReplayedText {
  String text;
  List<ChoreoRecordStepModel?> _suppliers;

  /// Where the last edit that changed [text] did so. Fixes applied together
  /// share it: the first one's step holds the edit, and the others' are empty.
  List<TextRange> _changed = [];

  _ReplayedText(this.text) : _suppliers = List.filled(text.length, null);

  /// Makes [edit]. What the learner [typed] over a correction is theirs, even
  /// where the two share letters.
  void apply(ChoreoEditModel edit, {required bool typed}) {
    final edited = edit.editedText(text);
    if (edited == text) return;

    if (typed) {
      _suppliers.fillRange(edit.offset, edit.offset + edit.length, null);
    }

    final suppliers = <ChoreoRecordStepModel?>[];
    final changed = <TextRange>[];
    var copied = 0;
    for (final change in edit.changesTo(text)) {
      suppliers.addAll(_suppliers.getRange(copied, change.offset));
      copied = change.offset + change.length;
      final start = suppliers.length;
      suppliers.addAll(List.filled(change.insert.length, null));
      final end = suppliers.length;
      changed.add(TextRange(start: start, end: end));

      // Punctuation taken out can only be marked on the letter it stood against.
      final beside = _beside(edited, start, end);
      if (beside != null &&
          change.insert.trim().isEmpty &&
          text.substring(change.offset, copied).trim().isNotEmpty) {
        changed.add(TextRange(start: beside, end: beside + 1));
      }
    }
    text = edited;
    _suppliers = suppliers..addAll(_suppliers.skip(copied));
    _changed = changed;
  }

  /// Marks what [step]'s correction supplied: all of an accepted one, but only
  /// what an automatic one changed, since it can carry the learner's own words.
  void credit(ChoreoRecordStepModel step) {
    final correction = step.correctionIn(text);
    if (correction == null) return;

    final automatic =
        step.acceptedOrIgnoredMatch?.status == PangeaMatchStatusEnum.automatic;
    for (final range in automatic ? _changed : [correction]) {
      final start = max(range.start, correction.start);
      final end = min(range.end, correction.end);
      if (start < end) _suppliers.fillRange(start, end, step);
    }
  }

  List<ChoreoRecordStepModel?> suppliersByCharacter() {
    // Punctuation counts for the word it stands against.
    for (final marks in _punctuation.allMatches(text)) {
      final beside = _beside(text, marks.start, marks.end);
      if (beside == null) continue;
      _suppliers[beside] ??= _suppliers
          .getRange(marks.start, marks.end)
          .nonNulls
          .firstOrNull;
    }

    final perCharacter = <ChoreoRecordStepModel?>[];
    var start = 0;
    for (final character in text.characters) {
      final end = start + character.length;
      perCharacter.add(_suppliers.getRange(start, end).nonNulls.firstOrNull);
      start = end;
    }
    return perCharacter;
  }

  /// Where in [text] the punctuation from [start] to [end] belongs: the unit
  /// before it or, at the start of a word, the one after it.
  static int? _beside(String text, int start, int end) {
    if (start > 0 && text[start - 1].trim().isNotEmpty) return start - 1;
    if (end < text.length && text[end].trim().isNotEmpty) return end;
    return null;
  }

  static final _punctuation = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
}
