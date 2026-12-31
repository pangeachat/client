import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_ui_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

PangeaToken _token(String text) => PangeaToken(
  text: PangeaTokenText(content: text, offset: 0, length: text.length),
  lemma: Lemma(text: text, saveVocab: true, form: text),
  pos: 'VERB',
  morph: const {},
);

final _content = MultipleChoicePracticeExercise(
  choices: {'따라', '걷다'},
  answers: {'따라'},
);

VocabAudioPracticeExerciseModel _listening() => VocabAudioPracticeExerciseModel(
  tokens: [_token('따라')],
  langCode: 'ko',
  multipleChoiceContent: _content,
  exampleMessage: const ExampleMessageInfo(exampleMessage: []),
);

VocabMeaningPracticeExerciseModel _meaning() =>
    VocabMeaningPracticeExerciseModel(
      tokens: [_token('따라')],
      langCode: 'ko',
      multipleChoiceContent: _content,
    );

bool _plays(
  MultipleChoicePracticeExerciseModel exercise, {
  bool isComplete = false,
  required bool messageAudioPlaying,
}) => AnalyticsPracticeUiController.shouldPlayChoiceAudio(
  exercise,
  isComplete: isComplete,
  messageAudioPlaying: messageAudioPlaying,
);

/// A learner can answer the listening exercise while its message is still
/// playing; the tap must not cut the message off (Will, 2026-12-14).
void main() {
  group('listening exercise', () {
    test('a tap while the message plays speaks no word', () {
      expect(_plays(_listening(), messageAudioPlaying: true), isFalse);
      expect(
        _plays(_listening(), isComplete: true, messageAudioPlaying: true),
        isFalse,
      );
    });

    test('a tap with the message stopped speaks the word', () {
      expect(_plays(_listening(), messageAudioPlaying: false), isTrue);
      // The finishing tap is a word tap like the rest (#8310).
      expect(
        _plays(_listening(), isComplete: true, messageAudioPlaying: false),
        isTrue,
      );
    });
  });

  group('meaning exercise keeps its behaviour', () {
    test('a tap speaks the word whether or not other audio plays', () {
      expect(_plays(_meaning(), messageAudioPlaying: false), isTrue);
      expect(_plays(_meaning(), messageAudioPlaying: true), isTrue);
    });

    test('the finishing tap replays the target instead', () {
      expect(
        _plays(_meaning(), isComplete: true, messageAudioPlaying: false),
        isFalse,
      );
    });
  });

  for (final leaves in [false, true]) {
    testWidgets(
      'a finished exercise ${leaves ? 'the session has left does not '
                'go' : 'goes'} on after its hold',
      (tester) async {
        const hold = Duration(seconds: 1);
        var on = true;
        var advanced = 0;
        final done = AnalyticsPracticeUiController.advanceAfterHold(
          hold: hold,
          isStillOn: () => on,
          advance: () async => advanced++,
        );
        await tester.pump(hold * 0.9);
        expect(advanced, 0);
        if (leaves) on = false;
        await tester.pump(hold);
        await done;
        expect(advanced, leaves ? 0 : 1);
      },
    );
  }

  group('an answer earns once its card has turned over', () {
    Future<List<String>> award(
      WidgetTester tester, {
      required Duration wait,
      bool leaves = false,
      required List<String> beforeTheFlipEnds,
    }) async {
      final log = <String>[];
      var on = true;
      final stillOn = AnalyticsPracticeUiController.awardAnswer(
        wait: wait,
        isStillOn: () => on,
        addToSession: () => log.add('session'),
        record: () async => log.add('record'),
      );
      await tester.pump(wait * 0.9);
      expect(log, beforeTheFlipEnds);
      if (leaves) on = false;
      await tester.pump(wait);
      expect(await stillOn, !leaves);
      return log;
    }

    const flip = GameChoiceCard.flip;
    testWidgets('and not before', (tester) async {
      final log = await award(tester, wait: flip, beforeTheFlipEnds: []);
      expect(log, ['session', 'record']);
    });

    testWidgets('and still earns, once, when the learner leaves meanwhile', (
      tester,
    ) async {
      final log = await award(
        tester,
        wait: flip,
        leaves: true,
        beforeTheFlipEnds: [],
      );
      expect(log, ['record']);
    });

    testWidgets('and at once where no card turns', (tester) async {
      await award(
        tester,
        wait: Duration.zero,
        beforeTheFlipEnds: ['session', 'record'],
      );
    });
  });
}
