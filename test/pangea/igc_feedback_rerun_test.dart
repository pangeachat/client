import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_request_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #9898: feedback is about the last check's answer, so the re-run asks about
/// the text that answer was made for.
///
/// The re-run used to send the composer's text with the learner's accepted
/// corrections already in it, alongside the answer made for the text before
/// them. The model was shown edits that no longer fit the text and told to
/// change them as little as possible, so it either repeated them or patched
/// only what was left: "¿Cómo se saludan los dos amigos se saludan?".
void main() {
  setUp(() => MatrixState.pangeaController = FakePangeaController());

  const checked = 'How do the two friends greet each other?';

  /// A controller whose composer follows its corrections, as the
  /// choreographer's does, and that records every request it sends.
  ({IgcController igc, List<IGCRequestModel> sent}) controller() {
    final sent = <IGCRequestModel>[];
    late final IgcController igc;
    igc = IgcController(
      (_) {},
      () {},
      composerText: () => igc.currentText ?? checked,
      fetch: (request) async {
        sent.add(request);
        return Result.value(
          _response(request.fullText, [
            _span(0, 6, '¿Cómo', 'translation'),
            _span(7, 15, 'se saludan los dos amigos', 'translation'),
          ]),
        );
      },
    );
    return (igc: igc, sent: sent);
  }

  test('undoing the applied corrections restores the checked text', () async {
    final (:igc, :sent) = controller();
    expect(await igc.fetchIGC(_request(checked)), isTrue);

    final first = igc.sortedMatches.first..selectBestChoice();
    igc.updateMatchStatus(first, PangeaMatchStatusEnum.accepted);
    expect(igc.currentText, startsWith('¿Cómo the two friends'));

    await igc.undoAppliedMatches();

    expect(igc.currentText, checked);
    expect(
      igc.matches.where(
        (m) =>
            m.updatedMatch.status == PangeaMatchStatusEnum.accepted ||
            m.updatedMatch.status == PangeaMatchStatusEnum.automatic,
      ),
      isEmpty,
    );
  });

  test('the feedback re-run asks about the text its answer was for', () async {
    final (:igc, :sent) = controller();
    expect(await igc.fetchIGC(_request(checked)), isTrue);

    final first = igc.sortedMatches.first..selectBestChoice();
    igc.updateMatchStatus(first, PangeaMatchStatusEnum.accepted);

    // What the choreographer does when the learner sends feedback.
    await igc.undoAppliedMatches();
    final composer = igc.currentText!;
    igc.clearMatches();
    igc.clearCurrentText();
    expect(await igc.rerunWithFeedback(composer, 'wrong'), isTrue);

    final rerun = sent.last;
    expect(rerun.fullText, checked);
    expect(rerun.feedback.single.content.originalInput, rerun.fullText);
  });

  // Negative control: without the undo, the re-run carries the corrected text
  // while its feedback carries the answer for the text before it.
  test('without the undo the two would disagree', () async {
    final (:igc, :sent) = controller();
    expect(await igc.fetchIGC(_request(checked)), isTrue);

    final first = igc.sortedMatches.first..selectBestChoice();
    igc.updateMatchStatus(first, PangeaMatchStatusEnum.accepted);
    final composer = igc.currentText!;
    igc.clearMatches();
    igc.clearCurrentText();
    await igc.rerunWithFeedback(composer, 'wrong');

    final rerun = sent.last;
    expect(rerun.feedback.single.content.originalInput, isNot(rerun.fullText));
  });
}

IGCRequestModel _request(String text) => IGCRequestModel(
  fullText: text,
  enableIGC: true,
  enableIT: true,
  userId: '@learner:test',
  prevMessages: const [],
  cefr: 'A1',
  l1: 'en',
  l2: 'es',
);

IGCResponseModel _response(String checked, List<Map<String, dynamic>> spans) =>
    IGCResponseModel.fromJson({
      'original_input': checked,
      'full_text_correction': null,
      'matches': spans,
      ModelKey.userL1: 'en',
      ModelKey.userL2: 'es',
    });

Map<String, dynamic> _span(
  int offset,
  int length,
  String replacement,
  String type,
) => {
  ModelKey.offset: offset,
  ModelKey.length: length,
  'choices': [
    {'value': replacement, 'type': 'suggestion'},
    {'value': 'Qué', 'type': 'distractor'},
  ],
  'type': type,
};
