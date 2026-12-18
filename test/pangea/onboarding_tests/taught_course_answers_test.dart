import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/languages/language_service.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../../utils/test_client.dart';
import '../get_test_client.dart';
import 'seed_language_store.dart';
import 'taught_course.dart';

/// A teacher, such as one whose account was made on the teacher dashboard,
/// skips onboarding: its answers come from its courses, and the app asks for
/// a language they don't give (client#10026). See `onboarding.instructions.md`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late final String deviceLanguage;

  /// Two languages the device doesn't speak.
  late final String taught;
  late final String otherTaught;

  setUpAll(() async {
    await seedLanguageStore();
    deviceLanguage = LanguageService.systemLanguage?.langCodeShort ?? 'en';
    final others = ['es', 'de', 'fr'].where((c) => c != deviceLanguage);
    taught = others.first;
    otherTaught = others.last;
  });

  setUp(() async {
    client = await getTestClient();
    // An account-data write comes back in sync, as it does from the server.
    FakeMatrixApi.client = client;
    serverHasNoAccountData([
      PangeaEventTypes.onboardingProgress,
      UserConstants.userProfile,
    ]);
  });

  tearDown(() async {
    FakeMatrixApi.client = null;
    await client.dispose();
  });

  void saveSettings(Map<String, Object?> settings) =>
      client.accountData[UserConstants.userProfile] = BasicEvent(
        type: UserConstants.userProfile,
        content: {UserConstants.userSettings: settings},
      );

  Map<String, Object?>? progress() =>
      client.accountData[PangeaEventTypes.onboardingProgress]?.content;

  TaughtCourseAnswers answersFrom(
    CourseProvider quests,
    SavedProfile saved, {
    Duration questReadTimeout = const Duration(seconds: 10),
  }) => TaughtCourseAnswers(
    client: client,
    courseProvider: quests,
    accountUpdater: saved,
    questReadTimeout: questReadTimeout,
  );

  /// What reaches the error reporter while [body] runs.
  Future<List<String>> reportsDuring(Future<void> Function() body) async {
    final reports = <String>[];
    final debugPrintBefore = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('error message:') ?? false) {
        reports.add(message!);
      }
    };
    try {
      await body();
    } finally {
      debugPrint = debugPrintBefore;
    }
    return reports;
  }

  group('the courses an account teaches', () {
    test('are the joined courses it administers, latest activity first', () {
      addCourse(client, id: '!old:x', l2: taught, active: DateTime(2026, 1));
      addCourse(client, id: '!new:x', l2: taught, active: DateTime(2026, 6));
      addCourse(client, id: '!learns:x', l2: taught, teaches: false);
      expect(client.taughtCourses.map((course) => course.id), [
        '!new:x',
        '!old:x',
      ]);
    });
  });

  group('skipping onboarding as a teacher', () {
    test('is for an account that administers a course', () {
      addCourse(client, id: '!c:x', l2: taught);
      expect(client.skipsOnboardingAsTeacher, isTrue);
    });

    test('is for an account that chose the teacher role', () {
      saveSettings({UserConstants.selfIdentifiedRole: 'teacher'});
      expect(client.skipsOnboardingAsTeacher, isTrue);
    });

    test('is not for a learner', () {
      addCourse(client, id: '!c:x', l2: taught, teaches: false);
      saveSettings({UserConstants.selfIdentifiedRole: 'student'});
      expect(client.skipsOnboardingAsTeacher, isFalse);
    });

    test('is not once it opened the pages in this session, even on a run an '
        'earlier session started', () async {
      saveSettings({UserConstants.selfIdentifiedRole: 'teacher'});
      client.accountData[PangeaEventTypes.onboardingProgress] = BasicEvent(
        type: PangeaEventTypes.onboardingProgress,
        content: {'started': true},
      );

      await client.markOnboardingStarted();

      expect(progress(), {'started': true});
      expect(client.skipsOnboardingAsTeacher, isFalse);
    });

    test(
      'is not once it opened the pages, whether or not the mark saved',
      () async {
        addCourse(client, id: '!c:x', l2: taught);
        // Without a client to sync to, the fake server refuses the write.
        FakeMatrixApi.client = null;
        await expectLater(client.markOnboardingStarted(), throwsA(anything));
        expect(progress(), isNull);
        expect(client.skipsOnboardingAsTeacher, isFalse);
      },
    );

    test('lets it into the app once set up, for this session only', () async {
      expect(client.teacherSetUpHere, isFalse);
      client.markTeacherSetUpHere();
      expect(client.teacherSetUpHere, isTrue);

      final nextSession = await getTestClient();
      addTearDown(nextSession.dispose);
      expect(nextSession.teacherSetUpHere, isFalse);
    });

    test('does not let in a client nobody is signed in to', () async {
      final signedOut = await prepareTestClient();
      addTearDown(signedOut.dispose);
      expect(signedOut.userID, isNull);
      expect(signedOut.teacherSetUpHere, isFalse);
    });
  });

  group('setting a teacher up from its courses', () {
    test('saves the course\'s language and level, the device\'s language and '
        'the teacher role, and finishes onboarding', () async {
      addCourse(client, id: '!c:x', l2: taught);
      final saved = SavedProfile();
      final quests = QuestsByRoom({
        '!c:x': quest(teaches: taught, level: LanguageLevelTypeEnum.b2),
      });

      expect(await answersFrom(quests, saved).saveAll(), isTrue);

      final settings = saved.profile.userSettings;
      expect(settings.targetLanguage, taught);
      expect(settings.sourceLanguage?.split('-').first, deviceLanguage);
      expect(settings.cefrLevel, LanguageLevelTypeEnum.b2);
      expect(settings.selfIdentifiedRole, UserType.teacher);
      expect(progress(), {'finished': true});
    });

    test('keeps the language and role the account saved', () async {
      addCourse(client, id: '!c:x', l2: taught);
      saveSettings({
        'source_language': otherTaught,
        UserConstants.selfIdentifiedRole: 'student',
      });
      final saved = SavedProfile();

      await answersFrom(
        QuestsByRoom({'!c:x': quest(teaches: taught)}),
        saved,
      ).saveAll();

      expect(saved.profile.userSettings.sourceLanguage, otherTaught);
      expect(saved.profile.userSettings.selfIdentifiedRole, UserType.student);
    });

    test('takes the course with the latest activity', () async {
      addCourse(client, id: '!old:x', l2: taught, active: DateTime(2026, 1));
      addCourse(client, id: '!new:x', l2: taught, active: DateTime(2026, 6));
      final saved = SavedProfile();
      final quests = QuestsByRoom({
        '!old:x': quest(teaches: taught, level: LanguageLevelTypeEnum.a1),
        '!new:x': quest(teaches: taught, level: LanguageLevelTypeEnum.c1),
      });

      await answersFrom(quests, saved).saveAll();

      expect(quests.asked, ['!new:x']);
      expect(saved.profile.userSettings.cefrLevel, LanguageLevelTypeEnum.c1);
    });

    test('finishes a run an earlier session started, keeping the languages '
        'it saved', () async {
      addCourse(client, id: '!c:x', l2: taught);
      saveSettings({'target_language': otherTaught, 'source_language': 'en'});
      client.accountData[PangeaEventTypes.onboardingProgress] = BasicEvent(
        type: PangeaEventTypes.onboardingProgress,
        content: {'started': true},
      );
      final saved = SavedProfile();
      final quests = QuestsByRoom({'!c:x': quest(teaches: taught)});

      expect(await answersFrom(quests, saved).saveAll(), isTrue);

      expect(quests.asked, isEmpty);
      expect(saved.profile.userSettings.targetLanguage, isNull);
      expect(saved.profile.userSettings.selfIdentifiedRole, UserType.teacher);
      expect(progress(), {'started': true, 'finished': true});
      expect(client.onboardingUnfinished, isFalse);
    });

    /// Saves no language and no mark, only the role when the account chose
    /// none, so the app asks for its language.
    Future<void> expectNoLanguage(
      CourseProvider quests, {
      Duration questReadTimeout = const Duration(seconds: 10),
    }) async {
      final saved = SavedProfile();
      expect(
        await answersFrom(
          quests,
          saved,
          questReadTimeout: questReadTimeout,
        ).saveAll(),
        isFalse,
      );
      expect(saved.writes, 1);
      expect(saved.profile.userSettings.targetLanguage, isNull);
      expect(saved.profile.userSettings.selfIdentifiedRole, UserType.teacher);
      expect(progress(), isNull);
    }

    test(
      'gives no language when the courses teach different languages',
      () async {
        addCourse(client, id: '!a:x', l2: taught);
        addCourse(client, id: '!b:x', l2: otherTaught);
        await expectNoLanguage(
          QuestsByRoom({
            '!a:x': quest(teaches: taught),
            '!b:x': quest(teaches: otherTaught),
          }),
        );
      },
    );

    test(
      'gives no language when the course teaches the device\'s language',
      () async {
        addCourse(client, id: '!c:x', l2: deviceLanguage);
        await expectNoLanguage(
          QuestsByRoom({'!c:x': quest(teaches: deviceLanguage)}),
        );
      },
    );

    test(
      'gives no language when the course\'s content does not load',
      () async {
        addCourse(client, id: '!c:x', l2: taught);
        await expectNoLanguage(QuestsByRoom({}));
      },
    );

    test('gives no language when another course records none, since it may '
        'teach another one', () async {
      addCourse(client, id: '!a:x', l2: taught, active: DateTime(2026, 6));
      addCourse(client, id: '!b:x', active: DateTime(2026, 1));
      await expectNoLanguage(
        QuestsByRoom({
          '!a:x': quest(teaches: taught),
          '!b:x': quest(teaches: otherTaught),
        }),
      );
    });

    test(
      'gives no language when the course\'s content is too slow to load',
      () async {
        addCourse(client, id: '!c:x', l2: taught);
        await expectNoLanguage(
          _NeverLoads(),
          questReadTimeout: const Duration(milliseconds: 20),
        );
      },
    );

    test('gives no language to a teacher with no course, and saves nothing '
        'over the role it chose', () async {
      saveSettings({UserConstants.selfIdentifiedRole: 'teacher'});
      final saved = SavedProfile();

      expect(await answersFrom(QuestsByRoom({}), saved).saveAll(), isFalse);

      expect(saved.writes, 0);
      expect(progress(), isNull);
    });

    test('takes the one course even when it records no language', () async {
      addCourse(client, id: '!c:x');
      final saved = SavedProfile();
      expect(
        await answersFrom(
          QuestsByRoom({'!c:x': quest(teaches: taught)}),
          saved,
        ).saveAll(),
        isTrue,
      );
      expect(saved.profile.userSettings.targetLanguage, taught);
    });
  });

  group('saving the languages a teacher picks', () {
    test('saves them with the level of a course that teaches the language '
        'picked, and the teacher role, and finishes onboarding', () async {
      addCourse(client, id: '!a:x', l2: taught);
      addCourse(client, id: '!b:x', l2: otherTaught);
      final saved = SavedProfile();

      await answersFrom(
        QuestsByRoom({
          '!a:x': quest(teaches: taught, level: LanguageLevelTypeEnum.a2),
          '!b:x': quest(teaches: otherTaught, level: LanguageLevelTypeEnum.c1),
        }),
        saved,
      ).saveLanguages(
        base: PLanguageStore.byLangCode(deviceLanguage)!,
        target: PLanguageStore.byLangCode(otherTaught)!,
      );

      final settings = saved.profile.userSettings;
      expect(settings.targetLanguage, otherTaught);
      expect(settings.sourceLanguage?.split('-').first, deviceLanguage);
      expect(settings.cefrLevel, LanguageLevelTypeEnum.c1);
      expect(settings.selfIdentifiedRole, UserType.teacher);
      expect(progress(), {'finished': true});
    });

    test('keeps the level the account has when no course teaches the '
        'language picked', () async {
      final saved = SavedProfile()
        ..profile = Profile.emptyProfile.copyWith(
          userSettings: Profile.emptyProfile.userSettings.copyWith(
            cefrLevel: LanguageLevelTypeEnum.b2,
          ),
        );

      await answersFrom(QuestsByRoom({}), saved).saveLanguages(
        base: PLanguageStore.byLangCode(otherTaught)!,
        target: PLanguageStore.byLangCode(taught)!,
      );

      expect(saved.profile.userSettings.targetLanguage, taught);
      expect(saved.profile.userSettings.cefrLevel, LanguageLevelTypeEnum.b2);
    });
  });

  group('saving an onboarding mark', () {
    test('reports a failure', () async {
      final reports = await reportsDuring(
        () => client.saveOnboardingMark(
          'started',
          Future.error(Exception('server unreachable')),
        ),
      );
      expect(reports, hasLength(1));
    });

    test('stops without a report once the account has logged out', () async {
      client.accessToken = null;
      final reports = await reportsDuring(
        () => client.saveOnboardingMark(
          'started',
          Future.error(Exception('M_UNKNOWN_TOKEN')),
        ),
      );
      expect(reports, isEmpty);
    });
  });

  group('the language question', () {
    test('starts on the language of the latest course', () {
      addCourse(client, id: '!old:x', l2: otherTaught, active: DateTime(2026));
      addCourse(client, id: '!new:x', l2: taught, active: DateTime(2026, 6));
      final answers = answersFrom(QuestsByRoom({}), SavedProfile());
      expect(answers.latestLanguage?.langCode, taught);
    });

    test(
      'takes the level of the course teaching the language picked',
      () async {
        addCourse(client, id: '!a:x', l2: taught);
        addCourse(client, id: '!b:x', l2: otherTaught);
        final answers = answersFrom(
          QuestsByRoom({
            '!a:x': quest(teaches: taught, level: LanguageLevelTypeEnum.a2),
            '!b:x': quest(
              teaches: otherTaught,
              level: LanguageLevelTypeEnum.c1,
            ),
          }),
          SavedProfile(),
        );

        expect(
          await answers.levelFor(PLanguageStore.byLangCode(otherTaught)!),
          LanguageLevelTypeEnum.c1,
        );
        expect(
          await answers.levelFor(PLanguageStore.byLangCode('en')!),
          isNull,
        );
      },
    );

    test('takes the level from an older course in the language when the '
        'latest one\'s content does not load', () async {
      addCourse(client, id: '!new:x', l2: taught, active: DateTime(2026, 6));
      addCourse(client, id: '!old:x', l2: taught, active: DateTime(2026, 1));
      final answers = answersFrom(
        QuestsByRoom({
          '!old:x': quest(teaches: taught, level: LanguageLevelTypeEnum.a2),
        }),
        SavedProfile(),
      );
      expect(
        await answers.levelFor(PLanguageStore.byLangCode(taught)!),
        LanguageLevelTypeEnum.a2,
      );
    });

    test('takes the level of a course that records no language', () async {
      addCourse(client, id: '!c:x');
      final answers = answersFrom(
        QuestsByRoom({
          '!c:x': quest(teaches: taught, level: LanguageLevelTypeEnum.b1),
        }),
        SavedProfile(),
      );
      expect(
        await answers.levelFor(PLanguageStore.byLangCode(taught)!),
        LanguageLevelTypeEnum.b1,
      );
      expect(
        await answers.levelFor(PLanguageStore.byLangCode(otherTaught)!),
        isNull,
      );
    });

    test('gives no level when the content is too slow to load', () async {
      addCourse(client, id: '!c:x', l2: taught);
      final answers = answersFrom(
        _NeverLoads(),
        SavedProfile(),
        questReadTimeout: const Duration(milliseconds: 20),
      );
      expect(
        await answers.levelFor(PLanguageStore.byLangCode(taught)!),
        isNull,
      );
    });
  });
}

/// Course content that never arrives, as from a server that doesn't answer.
class _NeverLoads extends MockCourseProvider {
  @override
  Future<CoursePlanModel?> getCourseByRoomId(String roomId) =>
      Completer<CoursePlanModel?>().future;
}
