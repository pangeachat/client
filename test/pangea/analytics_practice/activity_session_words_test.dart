import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

const _roomId = '!session:fakeServer.notExisting';

/// A learner whose vocabulary is [words], less those [removed] from it, as the
/// real service leaves them out.
class _Analytics implements AnalyticsDataService {
  _Analytics(this.words, {this.removed = const {}});

  final List<ConstructUses> words;
  final Set<ConstructIdentifier> removed;

  @override
  Set<ConstructIdentifier> get blockedConstructs => removed;

  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getAggregatedConstructs(
    ConstructTypeEnum type,
    String language,
  ) async => {for (final word in words) word.id: word};

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

ConstructUses _word(
  String lemma, {
  String roomId = _roomId,
  ConstructUseTypeEnum type = ConstructUseTypeEnum.wa,
  DateTime? at,
}) => ConstructUses(
  lemma: lemma,
  constructType: ConstructTypeEnum.vocab,
  category: 'noun',
  uses: [
    OneConstructUse(
      useType: type,
      lemma: lemma,
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: roomId,
        eventId: '\$message',
        timeStamp: at ?? DateTime.utc(2026),
      ),
      category: 'noun',
      form: lemma,
      xp: type.pointValue,
    ),
  ],
);

/// #10060 — what a practice of a finished activity session drills
/// (practice-exercises.instructions.md, "Session practice").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUp(() async => client = await getTestClient());
  tearDown(() => client.dispose());

  /// Picks the words of the session in [_roomId], whose activity teaches
  /// [planWords] in [planLanguage].
  Future<AnalyticsPracticeSessionModel> pick(
    _Analytics analytics, {
    List<String> planWords = const [],
    String planLanguage = 'es',
  }) {
    final room = Room(id: _roomId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(
      room,
      PangeaEventTypes.activityPlan,
      ActivityPlanModel(
        req: ActivityPlanRequest(
          topic: '',
          mode: '',
          objective: '',
          media: MediaEnum.nan,
          cefrLevel: LanguageLevelTypeEnum.a1,
          languageOfInstructions: 'en',
          targetLanguage: planLanguage,
          numberOfParticipants: 1,
        ),
        title: 'At the market',
        learningObjective: '',
        instructions: '',
        vocab: [for (final w in planWords) Vocab(lemma: w, pos: 'noun')],
        activityId: 'a1',
        roles: const {},
      ).toJson(),
    );
    final l1 = LanguageModel(langCode: 'en', displayName: 'English');
    final l2 = LanguageModel(langCode: 'es', displayName: 'Spanish');
    MatrixState.pangeaController = FakePangeaController(
      client: client,
      userL1: l1,
      userL2: l2,
      analytics: analytics,
    );
    return AnalyticsPracticeSessionRepo.get(
      ConstructTypeEnum.vocab,
      l1,
      l2,
      activityRoomId: _roomId,
    );
  }

  List<String> lemmas(AnalyticsPracticeSessionModel session) => [
    for (final point in session.plannedPoints) point.tokens.first.lemma.text,
  ];

  test('its own words and the target words, none from other chats', () async {
    final session = await pick(
      _Analytics([_word('fresa'), _word('perro', roomId: '!other:x')]),
      planWords: ['precio'],
    );
    expect(lemmas(session), unorderedEquals(['fresa', 'precio']));
    expect(session.activityRoomId, _roomId);
    expect(session.scopeLabel, 'At the market');
  });

  test(
    'words used in the session come before its other target words',
    () async {
      final used = [for (var i = 0; i < 10; i++) 'used$i'];
      final session = await pick(
        _Analytics([for (final w in used) _word(w)]),
        planWords: ['precio', 'queso', 'pan'],
      );
      expect(lemmas(session), unorderedEquals(used));
    },
  );

  test('a target word practised today or removed from the vocabulary is left '
      'out', () async {
    final session = await pick(
      _Analytics(
        [
          _word(
            'precio',
            roomId: '!other:x',
            type: ConstructUseTypeEnum.corLM,
            at: DateTime.now(),
          ),
        ],
        removed: {
          ConstructIdentifier(
            lemma: 'queso',
            type: ConstructTypeEnum.vocab,
            category: 'noun',
          ),
        },
      ),
      planWords: ['precio', 'queso', 'pan'],
    );
    expect(lemmas(session), ['pan']);
  });

  test("another language's target words are left out", () async {
    final session = await pick(
      _Analytics([_word('fresa')]),
      planWords: ['fromage'],
      planLanguage: 'fr',
    );
    expect(lemmas(session), ['fresa']);
    expect(session.scopeLabel, 'At the market');
  });

  test('with every word practised today, says they are paused', () async {
    await expectLater(
      pick(
        _Analytics([
          _word(
            'precio',
            roomId: '!other:x',
            type: ConstructUseTypeEnum.corLM,
            at: DateTime.now(),
          ),
        ]),
        planWords: ['precio'],
      ),
      throwsA(
        isA<InsufficientDataException>().having(
          (e) => e.pausedToday,
          'pausedToday',
          isTrue,
        ),
      ),
    );
  });

  for (final (reason, planWords, planLanguage) in [
    ('in another language', ['fromage'], 'fr'),
    ('with no words', const <String>[], 'es'),
  ]) {
    test('a session $reason is empty, not paused', () async {
      await expectLater(
        pick(
          _Analytics(const []),
          planWords: planWords,
          planLanguage: planLanguage,
        ),
        throwsA(
          isA<InsufficientDataException>()
              .having((e) => e.ofActivitySession, 'ofActivitySession', isTrue)
              .having((e) => e.pausedToday, 'pausedToday', isFalse),
        ),
      );
    });
  }
}
