import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';

/// #9877: the record's original text is what the learner typed.
///
/// A record starts when writing assistance first looks at the message, which
/// can be long before the learner finishes it: a pause while typing starts a
/// check. Nothing told the record about the typing that followed, so its
/// original text stayed the few words typed before the pause ("Hola. "), and
/// the next correction's step carried the rest of the message as if writing
/// assistance had written it. The activity summary reads the original text as
/// the learner's own words, and denied them a goal they had met.
void main() {
  /// The edits a composer reports as [typed] goes in one character at a time,
  /// the way a keyboard sends them. Returns the composer's text.
  String type(ChoreoRecordModel record, String composer, String typed) {
    for (final char in typed.split('')) {
      record.addLearnerEdit(before: composer, after: composer + char);
      composer += char;
    }
    return composer;
  }

  test('the original text follows the learner until a correction', () {
    // The check started during a pause after "Hola. ".
    final record = ChoreoRecordModel(
      originalText: 'Hola. ',
      choreoSteps: [],
      openMatches: [],
    );

    final typed = type(record, 'Hola. ', 'Me llamo Ana');
    // The check on send adds punctuation.
    record.addRecord('$typed?', match: _automatic('$typed?', 'Ana?'));

    expect(record.originalText, 'Hola. Me llamo Ana');
    // The step holds only the question mark the correction added.
    final edit = record.choreoSteps.single.edits!;
    expect(edit.offset, 18);
    expect(edit.length, 0);
    expect(edit.insert, '?');
    expect(record.stepText(), 'Hola. Me llamo Ana?');
  });

  test('typing after a correction joins the original text', () {
    final record = ChoreoRecordModel(
      originalText: 'hola',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord('Hola', match: _automatic('Hola', 'Hola'));

    final composer = type(record, 'Hola', ' amigo');

    expect(record.originalText, 'hola amigo');
    expect(record.choreoSteps, hasLength(1));
    expect(record.stepText(), composer);
  });

  test('an edit before a correction is a step of its own', () {
    final record = ChoreoRecordModel(
      originalText: 'como estas',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord('cómo estas', match: _automatic('cómo estas', 'cómo'));

    // The learner goes back to the start of the message.
    record.addLearnerEdit(before: 'cómo estas', after: '¿cómo estas');

    // The correction's step still says only what the correction changed; the
    // learner's edit is recorded after it, with no match.
    expect(record.originalText, 'como estas');
    expect(record.choreoSteps, hasLength(2));
    expect(record.choreoSteps.last.acceptedOrIgnoredMatch, isNull);
    expect(record.choreoSteps.last.edits!.insert, '¿');
    expect(record.stepText(), '¿cómo estas');
  });

  test('so is one to a word the correction left as it was', () {
    final record = ChoreoRecordModel(
      originalText: 'a la casa',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord('à la casa', match: _automatic('à la casa', 'à la'));

    record.addLearnerEdit(before: 'à la casa', after: "à l'casa");

    // Put in the original text, it would leave no "à la" for the correction.
    expect(record.originalText, 'a la casa');
    expect(record.choreoSteps, hasLength(2));
    expect(record.choreoSteps.last.acceptedOrIgnoredMatch, isNull);
    expect(record.stepText(), "à l'casa");
  });

  test('a record that lost track of the composer keeps what it has', () {
    // An accepted orchestrator suggestion fills the composer without a step,
    // so the record still reads "" while the composer holds the suggestion.
    // Folding the next keystroke in would score the suggestion as the
    // learner's own words (#9095).
    final record = ChoreoRecordModel(
      originalText: '',
      choreoSteps: [],
      openMatches: [],
    );

    type(record, '¿Qué desea?', ' Sí');

    expect(record.originalText, '');
    expect(record.choreoSteps, isEmpty);
  });

  test('an undone correction leaves the record', () {
    final record = ChoreoRecordModel(
      originalText: 'te gusta',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord('¿Te gusta', match: _automatic('¿Te gusta', '¿Te'));

    final undone = record.undoCorrection(
      record.choreoSteps.last,
      textAfter: 'te gusta',
    );

    expect(undone, isTrue);
    expect(record.choreoSteps, isEmpty);
    // And the record follows the learner again.
    final composer = type(record, 'te gusta', ' patinar');
    expect(record.originalText, 'te gusta patinar');
    expect(record.stepText(), composer);
  });

  test('an undone correction under a later one stops claiming it', () {
    final record = ChoreoRecordModel(
      originalText: 'hola como estas',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord(
      'Hola como estas',
      match: _automatic('Hola como estas', 'Hola'),
    );
    final capital = record.choreoSteps.last;
    record.addRecord(
      'Hola cómo estas',
      match: _automatic('Hola cómo estas', 'cómo'),
    );

    record.undoCorrection(capital, textAfter: 'hola cómo estas');

    expect(record.stepText(), 'hola cómo estas');
    expect(
      [
        for (final step in record.choreoSteps)
          if (step.acceptedOrIgnoredMatch?.status.isOpen == false)
            step.selectedChoice,
      ],
      ['cómo'],
    );
    final undone = record.choreoSteps.first.acceptedOrIgnoredMatch!;
    expect(undone.status, PangeaMatchStatusEnum.viewed);
    expect(undone.match.selectedChoice, isNull);
  });

  test('the saved record reads back the same', () {
    final record = ChoreoRecordModel(
      originalText: 'hola',
      choreoSteps: [],
      openMatches: [],
    );
    record.addRecord('Hola', match: _automatic('Hola', 'Hola'));
    var composer = type(record, 'Hola', ' amigo');
    record.addLearnerEdit(before: composer, after: '¡$composer');
    composer = '¡$composer';

    final saved = ChoreoRecordModel.fromJson(record.toJson());

    expect(saved.originalText, 'hola amigo');
    expect(saved.stepText(), composer);
  });
}

/// An automatic correction as the record receives it: already applied, so its
/// span is the replacement, inside the text after the correction.
PangeaMatch _automatic(String textAfter, String replacement) {
  final offset = textAfter.indexOf(replacement);
  return PangeaMatch(
    match: SpanData(
      message: null,
      shortMessage: null,
      choices: [
        SpanChoice(
          value: replacement,
          type: SpanChoiceTypeEnum.suggestion,
          selected: true,
          timestamp: DateTime.utc(2026, 11, 21),
        ),
      ],
      offset: offset,
      length: replacement.length,
      fullText: textAfter,
      type: ReplacementTypeEnum.punct,
      rule: null,
    ),
    status: PangeaMatchStatusEnum.automatic,
  );
}
