import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:async/async.dart' show Result;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' hide Profile, Result;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_notifier.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_page.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/ongoing_analytics_practice_session_view.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_emoji_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import '../get_test_client.dart';
import 'listening_exercise_test.dart';

/// What practice does when an exercise cannot be loaded
/// (practice-exercises.instructions.md, "Loading").

PangeaToken _token(String word) => PangeaToken(
  text: PangeaTokenText(content: word, offset: 0, length: word.length),
  lemma: Lemma(text: word, saveVocab: true, form: word),
  pos: 'NOUN',
  morph: const {},
);

final _listening = MessagePracticeExerciseRequest(
  userL1: 'en',
  userL2: 'es',
  exerciseQualityFeedback: null,
  target: PracticeTarget(
    tokens: [_token('bonito')],
    exerciseType: PracticeExerciseTypeEnum.lemmaAudio,
  ),
);

final _content = MultipleChoicePracticeExercise(
  choices: {'bonito', 'feo'},
  answers: {'bonito'},
);

MultipleChoicePracticeExerciseModel _heardIn(String eventId) =>
    VocabAudioPracticeExerciseModel(
      tokens: [_token('bonito')],
      langCode: 'es',
      multipleChoiceContent: _content,
      roomId: '!room:fakeServer.notExisting',
      eventId: eventId,
      exampleMessage: const ExampleMessageInfo(exampleMessage: []),
    );

final _meaning = VocabMeaningPracticeExerciseModel(
  tokens: [_token('bonito')],
  langCode: 'es',
  multipleChoiceContent: _content,
);

AnalyticsPracticeSessionModel _session({bool offline = false}) =>
    AnalyticsPracticeSessionModel.vocab(
      words: [
        for (final word in ['bonito', 'que'])
          PracticeWord(
            token: _token(word),
            types: {PracticeExerciseTypeEnum.lemmaAudio},
          ),
      ],
      vocabTypes: {PracticeExerciseTypeEnum.lemmaAudio},
      userL1: 'en',
      userL2: 'es',
      offline: offline,
    );

void main() {
  group('a listening exercise whose message cannot be used', () {
    /// The word has [messages] to hear, of which [unusable] cannot be used.
    Future<(MultipleChoicePracticeExerciseModel, List<String>)> load({
      required List<String> messages,
      required Set<String> unusable,
    }) async {
      final loaded = <String>[];
      final exercise = await PracticeSessionController.loadUsable(
        _listening,
        (req) async {
          if (req.target.exerciseType ==
              PracticeExerciseTypeEnum.lemmaMeaning) {
            return _meaning;
          }
          final left = messages.where(
            (id) => !req.unusableExampleIds.contains(id),
          );
          // The generator's own fallback, with no message left.
          return left.isEmpty ? _meaning : _heardIn(left.first);
        },
        (exercise) async {
          if (exercise is! VocabAudioPracticeExerciseModel) return;
          loaded.add(exercise.eventId!);
          if (unusable.contains(exercise.eventId)) {
            throw const UnusableListeningMessageException('too_short');
          }
        },
        isCurrent: () => true,
      );
      return (exercise, loaded);
    }

    test('is made from another message with the word', () async {
      final (exercise, loaded) = await load(
        messages: ['a', 'b'],
        unusable: {'a'},
      );
      expect(exercise, isA<VocabAudioPracticeExerciseModel>());
      expect(loaded, ['a', 'b']);
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        contains('listening_message_too_short'),
      );
    });

    test('becomes a meaning exercise when it was the only one', () async {
      final (exercise, loaded) = await load(messages: ['a'], unusable: {'a'});
      expect(exercise, same(_meaning));
      expect(loaded, ['a']);
    });

    test('becomes a meaning exercise after three messages', () async {
      final ids = ['a', 'b', 'c', 'd'];
      final (exercise, loaded) = await load(
        messages: ids,
        unusable: ids.toSet(),
      );
      expect(exercise, same(_meaning));
      expect(loaded, ['a', 'b', 'c']);
    });

    test('any other failure is not tried again', () async {
      var tries = 0;
      await expectLater(
        PracticeSessionController.loadUsable(
          _listening,
          (_) async => _heardIn('a'),
          (_) async {
            tries++;
            throw Exception('network');
          },
          isCurrent: () => true,
        ),
        throwsException,
      );
      expect(tries, 1);
    });

    test('a session replaced meanwhile tries no other message', () async {
      var current = true;
      var generated = 0;
      await expectLater(
        PracticeSessionController.loadUsable(
          _listening,
          (_) async {
            generated++;
            return _heardIn('a');
          },
          (_) async {
            current = false;
            throw const UnusableListeningMessageException('too_short');
          },
          isCurrent: () => current,
        ),
        throwsA(isA<UnusableListeningMessageException>()),
      );
      expect(generated, 1);
    });
  });

  group('a session none of whose exercises load', () {
    /// Every exercise fails: nothing the generators need is set up.
    Future<Object?> failToLoad(PracticeSessionController controller) async {
      try {
        await controller.getNextExercise(
          (_) async => controller.skipExercise(),
          (_) async {},
        );
        return null;
      } catch (e) {
        return e;
      }
    }

    test('says it failed, not that everything was practised', () async {
      final controller = PracticeSessionController()..session = _session();
      expect(
        await failToLoad(controller),
        allOf(isNotNull, isNot(isA<InsufficientDataException>())),
      );
      expect(controller.session!.loadFailed, isTrue);
      expect(controller.progress, 0);
      // And again when Start asks after the failure.
      expect(
        await failToLoad(controller),
        allOf(isNotNull, isNot(isA<InsufficientDataException>())),
      );
    });

    test('says there is nothing to practise when no word has emojis, unless a '
        'look-up failed', () async {
      Future<Object?> failWith(List<Object?> fetchErrors) {
        final left = [...fetchErrors];
        return failToLoad(
          PracticeSessionController(
            makeExercise: (_, {required messageInfo}) async =>
                Result.error(NoExerciseContentException(left.removeAt(0))),
          )..session = _session(),
        );
      }

      expect(await failWith([null, null]), isA<InsufficientDataException>());
      expect(await failWith([null, 'unreachable']), 'unreachable');
      expect(await failWith(['unreachable', null]), 'unreachable');
    });

    test('offline, says what this device lacks', () async {
      final controller = PracticeSessionController()
        ..session = _session(offline: true);
      expect(
        await failToLoad(controller),
        isA<InsufficientDataException>().having(
          (e) => e.offline,
          'offline',
          isTrue,
        ),
      );
    });

    test('keeps its start page until Start is tapped', () {
      final state = PracticeSessionState(ConstructTypeEnum.vocab);
      state.sessionController.session = _session()
        ..incrementSkippedActivities()
        ..incrementSkippedActivities();
      expect(state.awaitingStart, isTrue);

      state.practiceExerciseState.value = AsyncState.error(Exception());
      expect(state.awaitingStart, isFalse);
    });

    test('is not one whose exercises the learner skipped', () async {
      final controller = PracticeSessionController()
        ..session = (_session()..markStarted());
      controller
        ..skipExercise()
        ..skipExercise();
      expect(controller.session!.isComplete, isTrue);
      expect(controller.session!.loadFailed, isFalse);
      // Nothing left, so the page finishes the session.
      expect(await failToLoad(controller), isNull);
    });

    test('a finished session does not go back to its start page', () {
      final state = PracticeSessionState(ConstructTypeEnum.vocab);
      state.sessionController.session = _session()
        ..completeExercise()
        ..completeExercise();
      expect(state.awaitingStart, isFalse);
    });
  });

  group('the failure screen', () {
    late Client client;
    late SharedPreferences store;

    setUpAll(() async => store = await setUpListeningTests());
    setUp(() async => client = await getTestClient());
    tearDown(() async => client.dispose());

    testWidgets('offers another try', (tester) async {
      final practice = _FailedPractice();
      await pumpListening(
        tester,
        client: client,
        store: store,
        child: OngoingAnalyticsPracticeSessionView(practice),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Oops, something went wrong…'), findsOneWidget);
      expect(
        tester.widget<BotFace>(find.byType(BotFace)).expression,
        BotExpression.addled,
      );
      await tester.tap(find.text('Try again'));
      expect(practice.starts, 1);
    });

    testWidgets('names the cause when it is known', (tester) async {
      final practice = _FailedPractice(http.ClientException('unreachable'));
      await pumpListening(
        tester,
        client: client,
        store: store,
        child: OngoingAnalyticsPracticeSessionView(practice),
      );

      expect(find.text('No connection to the server'), findsOneWidget);
      expect(find.text('Oops, something went wrong…'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}

class _FailedPractice with Diagnosticable implements AnalyticsPracticeState {
  _FailedPractice([Object? error])
    : practiceExerciseState = ValueNotifier(
        AsyncState.error(error ?? Exception('nothing loaded')),
      );

  int starts = 0;

  @override
  final ExerciseNotifier practiceExerciseState;

  @override
  MultipleChoicePracticeExerciseModel? get practiceExercise => null;

  @override
  final AnalyticsPracticeNotifier notifier = AnalyticsPracticeNotifier();

  @override
  final AnalyticsPracticeDataService data = AnalyticsPracticeDataService();

  @override
  final PracticeSessionController session = PracticeSessionController();

  @override
  AnalyticsPractice get widget => AnalyticsPractice(
    type: ConstructTypeEnum.vocab,
    closeIcon: Icons.close,
    closeTooltip: '',
    close: () {},
  );

  @override
  Future<void> startSession({bool begin = false}) async => starts++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
