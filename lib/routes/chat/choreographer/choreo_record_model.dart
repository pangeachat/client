import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';

import 'package:fluffychat/routes/chat/choreographer/choreo_edit_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'completed_it_step_model.dart';

/// this class lives within a [PangeaIGCEvent]
/// it always has a [RepresentationEvent] parent
/// These live as separate event so that anyone can add and edit grammar checks
/// to a representation
/// It represents the real-time changes to a text
/// TODO - start saving senderL2Code in choreoRecord to be able better decide the useType

class ChoreoRecordModel {
  /// ordered versions of the representation, with first being original and last
  /// being the final sent text
  /// there is not a 1-to-1 map from steps to matches
  final List<ChoreoRecordStepModel> choreoSteps;
  final List<PangeaMatch> openMatches;

  /// What the learner typed, before any step changed it. The activity summary
  /// reads it as the learner's own words, so it follows their edits after the
  /// record begins ([addLearnerEdit]).
  String get originalText => _originalText;
  String _originalText;

  /// Texts the learner pasted into the composer. Their tokens are excluded
  /// from construct uses. Serialized with the record: the activity summary
  /// scores a message from the record loaded back off the event, not the
  /// live one, so provenance held only in memory reads as self-written
  /// (#9095).
  final Set<String> _pastedStrings = {};

  /// Texts inserted by accepting an orchestrator suggestion chip. Their tokens
  /// score as the suggestion use type, not as self-written language (#7665).
  /// Orchestrator suggestions are deprecated. The recording stays because a
  /// similar assistance flow may replace them and inherit it; any such flow is
  /// serialized here the same way (#9095).
  final Set<String> _suggestionStrings = {};

  ChoreoRecordModel({
    required this.choreoSteps,
    required this.openMatches,
    required String originalText,
  }) : _originalText = originalText;

  Set<String> get pastedStrings => _pastedStrings;
  Set<String> get suggestionStrings => _suggestionStrings;

  factory ChoreoRecordModel.fromJson(
    Map<String, dynamic> json, [
    String? defaultOriginalText,
  ]) {
    final stepsRaw = json[_stepsKey];
    String? originalText = json[_originalTextKey];

    List<ChoreoRecordStepModel> steps = [];
    final stepContent = (jsonDecode(stepsRaw ?? "[]") as Iterable);

    if (stepContent.isNotEmpty &&
        originalText == null &&
        stepContent.first["txt"] is String) {
      originalText = stepContent.first["txt"];
    }

    if (stepContent.every((step) => step["txt"] is! String)) {
      steps = stepContent
          .map((e) => ChoreoRecordStepModel.fromJson(e))
          .toList()
          .cast<ChoreoRecordStepModel>();
    } else {
      String? currentEdit = originalText;
      for (final content in stepContent) {
        final String textBefore = content["txt"] ?? "";
        String textAfter = textBefore;

        currentEdit ??= textBefore;

        // typically, taking the original text and applying the edits from the choreo steps
        // will yield a correct result, but it's possible the user manually changed the text
        // between steps, so we need handle that by adding an extra step
        if (textBefore != currentEdit) {
          final edits = ChoreoEditModel.fromText(
            originalText: currentEdit,
            editedText: textBefore,
          );

          steps.add(ChoreoRecordStepModel(edits: edits));
          currentEdit = textBefore;
        }

        int offset = 0;
        int length = 0;
        String insert = "";

        ChoreoRecordStepModel step = ChoreoRecordStepModel.fromJson(content);
        if (step.acceptedOrIgnoredMatch != null) {
          final SpanData? match = step.acceptedOrIgnoredMatch?.match;
          final correction = match?.bestChoice;
          if (correction != null) {
            offset = match!.offset;
            length = match.length;
            insert = correction.value;
          }
        } else if (step.itStep != null) {
          final chosen = step.itStep!.chosenContinuance;
          if (chosen != null) {
            offset = (content["txt"] ?? "").length;
            insert = chosen.text;
          }
        }

        if (textBefore.length - offset - length < 0) {
          length = textBefore.length - offset;
        }

        textAfter = textBefore.replaceRange(offset, offset + length, insert);

        final edits = ChoreoEditModel.fromText(
          originalText: currentEdit,
          editedText: textAfter,
        );

        currentEdit = textAfter;
        step = ChoreoRecordStepModel(
          edits: edits,
          acceptedOrIgnoredMatch: step.acceptedOrIgnoredMatch,
          itStep: step.itStep,
        );
        steps.add(step);
      }
    }

    if (originalText == null &&
        (steps.isNotEmpty || defaultOriginalText == null)) {
      throw Exception(
        "originalText cannot be null, please provide a valid original text",
      );
    }

    final record = ChoreoRecordModel(
      choreoSteps: steps,
      originalText: originalText ?? defaultOriginalText!,
      openMatches: (jsonDecode(json[_openMatchesKey] ?? "[]") as Iterable)
          .map((e) {
            return PangeaMatch.fromJson(e);
          })
          .toList()
          .cast<PangeaMatch>(),
    );
    record._pastedStrings.addAll(_stringsFromJson(json[_pastedStringsKey]));
    record._suggestionStrings.addAll(
      _stringsFromJson(json[_suggestionStringsKey]),
    );
    return record;
  }

  /// Records saved before #9095 carry neither key.
  static List<String> _stringsFromJson(dynamic raw) =>
      raw == null ? const [] : (raw as List).cast<String>();

  static const _stepsKey = "stps";
  static const _openMatchesKey = "mtchs";
  static const _originalTextKey = "ogtxt_v2";
  static const _pastedStringsKey = "pstd";
  static const _suggestionStringsKey = "sugg";

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{};
    data[_stepsKey] = jsonEncode(choreoSteps.map((e) => e.toJson()).toList());
    data[_openMatchesKey] = jsonEncode(
      openMatches.map((e) => e.toJson()).toList(),
    );
    data[_originalTextKey] = originalText;
    data[_pastedStringsKey] = _pastedStrings.toList();
    data[_suggestionStringsKey] = _suggestionStrings.toList();
    return data;
  }

  bool get includedIT => choreoSteps.any((step) {
    return step.acceptedOrIgnoredMatch?.status ==
            PangeaMatchStatusEnum.accepted &&
        (step.acceptedOrIgnoredMatch?.isOutOfTargetMatch ?? false);
  });

  bool get includedIGC => choreoSteps.any((step) {
    return step.acceptedOrIgnoredMatch?.status ==
            PangeaMatchStatusEnum.accepted &&
        (step.acceptedOrIgnoredMatch?.isGrammarMatch ?? false);
  });

  bool endedWithIT(String sent) {
    return includedIT && !includedIGC && stepText() == sent;
  }

  /// Get the text at [stepIndex]
  ///
  /// Replay stops early at the first edit that does not apply to the text built
  /// so far, returning what has accumulated. A record built in-session is
  /// self-consistent — [addRecord] diffs against [stepText] before appending —
  /// but [fromJson] recovers [originalText] from stored step content and falls
  /// back to a default, so a deserialized record can carry edits whose offsets
  /// were measured against different text (Sentry CLIENT-E42, where an offset
  /// of 18 landed on an 11-character string and `replaceRange` threw out of the
  /// model, mid-send).
  ///
  /// Stopping beats skipping the one bad edit: every later edit's offset is
  /// measured against the text its predecessor was supposed to produce, so once
  /// one fails to apply the rest of the chain describes a string that no longer
  /// exists, and applying it anyway would return plausible-looking wrong text.
  String stepText({int? stepIndex}) {
    stepIndex ??= choreoSteps.length - 1;
    if (stepIndex >= choreoSteps.length) {
      throw RangeError.index(stepIndex, choreoSteps, "index out of range");
    }

    if (stepIndex < 0) return originalText;

    String text = originalText;
    for (int i = 0; i <= stepIndex; i++) {
      final step = choreoSteps[i];
      if (step.edits == null) continue;
      final edits = step.edits!;

      if (edits.offset < 0 ||
          edits.length < 0 ||
          edits.offset + edits.length > text.length) {
        return text;
      }

      text = text.replaceRange(
        edits.offset,
        edits.offset + edits.length,
        edits.insert,
      );
    }

    return text;
  }

  /// Where the words that the correction at [stepIndex] put in now sit in
  /// [stepText], in grapheme clusters, once the edits after it have moved them.
  /// Null when the record does not hold them where the match says, as in one
  /// rebuilt from an old event.
  ({int start, int end})? correctedSpan(int stepIndex) {
    final match = choreoSteps[stepIndex].acceptedOrIgnoredMatch?.match;
    final choice = match?.selectedChoice?.value;
    if (match == null || choice == null) return null;

    final corrected = stepText(stepIndex: stepIndex).characters;
    final placed = corrected.skip(match.offset).take(match.length);
    if (placed.toString() != choice) return null;

    // Edits count UTF-16 units.
    var start = corrected.take(match.offset).toString().length;
    var end = start + choice.length;
    for (final step in choreoSteps.skip(stepIndex + 1)) {
      final edit = step.edits;
      if (edit == null) return null;
      final moved = edit.insert.length - edit.length;
      final editEnd = edit.offset + edit.length;
      if (edit.offset >= end) continue;
      if (editEnd <= start) {
        start += moved;
      } else {
        start = min(start, edit.offset);
        end = max(end, editEnd);
      }
      end += moved;
    }

    final text = stepText();
    if (start < 0 || end < start || end > text.length) return null;
    return (
      start: text.substring(0, start).characters.length,
      end: text.substring(0, end).characters.length,
    );
  }

  void addRecord(
    String text, {
    PangeaMatch? match,
    CompletedITStepModel? step,
  }) {
    if (match != null && step != null) {
      throw Exception("match and step should not both be defined");
    }

    final edit = ChoreoEditModel.fromText(
      originalText: stepText(),
      editedText: text,
    );

    choreoSteps.add(
      ChoreoRecordStepModel(
        edits: edit,
        acceptedOrIgnoredMatch: match,
        itStep: step,
      ),
    );
  }

  /// Records the learner's edit of the composer from [before] to [after]. A
  /// record begins at the first check, often mid-sentence, and without this
  /// kept only the words typed before it (#9877). An edit after every step's
  /// change joins [originalText]; any other is a step with no match, so a
  /// correction's step holds only what the correction changed.
  void addLearnerEdit({required String before, required String after}) {
    if (before == after) return;
    // The record parts from the composer only after a change it does not
    // model, such as an orchestrator suggestion's insert; reading on would
    // score that text as the learner's own (#9095).
    // silent-ok: the record keeps what it has
    if (stepText() != before) return;

    final edit = ChoreoEditModel.fromText(
      originalText: before,
      editedText: after,
    );
    final inOriginal = _beforeAllSteps(edit);
    if (inOriginal != null) {
      _originalText = inOriginal.editedText(_originalText);
    } else {
      choreoSteps.add(ChoreoRecordStepModel(edits: edit));
    }
  }

  /// Takes back [step], a correction the learner undid, leaving the composer
  /// at [textAfter]; false when [step] is not in this record. The last step
  /// leaves the record. An earlier one, which later steps were measured
  /// against, stays as a plain edit with the undo after it.
  bool undoCorrection(ChoreoRecordStepModel step, {required String textAfter}) {
    final index = choreoSteps.indexWhere((s) => identical(s, step));
    if (index < 0) return false;
    if (index == choreoSteps.length - 1 &&
        stepText(stepIndex: index - 1) == textAfter) {
      choreoSteps.removeAt(index);
      return true;
    }
    choreoSteps[index] = ChoreoRecordStepModel(edits: step.edits);
    addRecord(textAfter);
    return true;
  }

  /// [edit], made to the latest step's text, as the same edit to
  /// [originalText]; null when it starts before or inside some step's change.
  ChoreoEditModel? _beforeAllSteps(ChoreoEditModel edit) {
    var offset = edit.offset;
    for (final step in choreoSteps.reversed) {
      final changed = step.edits;
      if (changed == null) return null;
      if (offset < changed.offset + changed.insert.length) return null;
      offset -= changed.insert.length - changed.length;
    }
    return ChoreoEditModel(
      offset: offset,
      length: edit.length,
      insert: edit.insert,
    );
  }

  void addPastedString(String value) => _pastedStrings.add(value);
  void addSuggestionString(String value) => _suggestionStrings.add(value);
}

/// A new ChoreoRecordStep is saved in the following cases:
/// 1) before every system-provided text is accepted, if final text is different
/// from last step
/// 2) on the acceptance of system-provided text
/// 3) on message send, if final text is different from last step
/// 4) on the acceptance of an it step
/// 5) on the start of it
///
/// Example 1:
/// the user types "hey ther"
/// IGC suggests "there"
/// user accepts "there" correction
/// text is now "hey there"
/// A step is made for the original input 'hey there' and a step is made for system suggestion
///
/// Example 2:
/// user write "hi friend"
/// a step is made for the original input 'hi friend'
/// the user selects IT and a step is made
/// the user chooses "hola" and a step is saved
/// adds "amigo" and a step saved
class ChoreoRecordStepModel {
  /// Edits that, when applied to the previous step's text,
  /// will provide the current step's text
  /// Should always exist, except when using fromJSON
  /// on old version of ChoreoRecordStep
  final ChoreoEditModel? edits;

  /// all matches throughout edit process,
  /// including those open, accepted and ignored
  /// last step in list may contain open
  final PangeaMatch? acceptedOrIgnoredMatch;

  final CompletedITStepModel? itStep;

  ChoreoRecordStepModel({
    this.edits,
    this.acceptedOrIgnoredMatch,
    this.itStep,
  }) {
    if (itStep != null && acceptedOrIgnoredMatch != null) {
      throw Exception(
        "itStep and acceptedOrIgnoredMatch should not both be defined",
      );
    }
  }

  factory ChoreoRecordStepModel.fromJson(Map<String, dynamic> json) {
    return ChoreoRecordStepModel(
      edits: json[_editKey] != null
          ? ChoreoEditModel.fromJson(json[_editKey])
          : null,
      acceptedOrIgnoredMatch: json[_acceptedOrIgnoredMatchKey] != null
          ? PangeaMatch.fromJson(json[_acceptedOrIgnoredMatchKey])
          : null,
      itStep: json[_stepKey] != null
          ? CompletedITStepModel.fromJson(json[_stepKey])
          : null,
    );
  }

  static const _editKey = "edits_v2";
  static const _acceptedOrIgnoredMatchKey = "mtch";
  static const _stepKey = "stp";

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{};
    data[_editKey] = edits?.toJson();

    if (acceptedOrIgnoredMatch != null) {
      data[_acceptedOrIgnoredMatchKey] = acceptedOrIgnoredMatch?.toJson();
    }

    if (itStep != null) {
      data[_stepKey] = itStep?.toJson();
    }

    return data;
  }

  List<String>? get choices {
    if (itStep != null) {
      return itStep!.continuances.map((e) => e.text).toList().cast<String>();
    }

    return acceptedOrIgnoredMatch?.match.choices
        ?.map((e) => e.value)
        .toList()
        .cast<String>();
  }

  String? get selectedChoice {
    if (itStep != null) {
      return itStep!.chosenContinuance?.text;
    }

    return acceptedOrIgnoredMatch?.match.selectedChoice?.value;
  }

  bool get isGrammarErrorPracticeTarget {
    final match = acceptedOrIgnoredMatch;
    if (match == null) return false;

    // A translation fix is vocab, not grammar: it stays out of grammar
    // practice (practice-exercises.instructions.md, Session Lifecycle).
    // [PangeaMatch.isGrammarMatch] alone still counts today's translation
    // edits as grammar (pangeachat/.github#479).
    return match.isGrammarMatch &&
        !match.isTranslationMatch &&
        match.match.bestChoice != null &&
        match.status == PangeaMatchStatusEnum.accepted;
  }
}

// Example flow
// hello my name is Jordan! Im typing a message

// igc called, step saved with matchIndex = null

// click Im and fixed

// hello my name is Jordan! I'm typing a message

// igc called, step saved with matchIndex equal to i'm index

// hello my name is Jordan! I'm typing a message

// igc called, step saved with matchIndex = null

// class ITStepRecord {
//   List<ContinuanceRecord> allContinuances;

//   /// continuances that were clicked but not selected
//   List<int> clicked;

//   ITStepRecord({required this.continuances});
// }

// class ContinuanceRecord {}
