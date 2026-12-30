import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/avatar_provider.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_navigation_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_navigation_result.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_code_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/custom_course_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/free_trial_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/joined_course_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/user_type_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../get_test_client.dart';
import 'seed_language_store.dart';
import 'taught_course.dart';

/// Failure and skip branches the onboarding doc describes. See
/// `onboarding.instructions.md` § Joining a course during onboarding and
/// § The course request.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async {
    await seedLanguageStore();
    client = await getTestClient();
  });

  tearDownAll(() => client.dispose());

  test(
    'a failed save after a class-link join stays on the role page and retries from the course',
    () async {
      final courses = _LinkCourseProvider();
      // The role is saved first; the second save is the course's languages.
      final updater = _FailingUpdater(failCall: 2);
      final roleStep = UserTypeOnboardingStep(
        client: client,
        state: OnboardingStateController(
          accountUpdater: updater,
          courseProvider: courses,
          avatarProvider: MockAvatarProvider(),
          trialInfoProvider: MockTrialInfoProvider(),
        ),
        maxRemainingSteps: 4,
      )..setUserType(UserType.student);
      final nav = OnboardingNavigationController(initialStep: roleStep);

      expect(await nav.forward(), isA<ErrorNavigationResult>());
      expect(nav.step, same(roleStep));
      expect(courses.joins, 1);

      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.step, isA<JoinedCourseOnboardingStep>());
      expect(courses.joins, 1);
    },
  );

  group('an account already in a course (#10384)', () {
    UserTypeOnboardingStep roleStep(
      CourseProvider courses, {
      UserType role = UserType.student,
    }) => UserTypeOnboardingStep(
      client: client,
      state: OnboardingStateController(
        accountUpdater: MockAccountUpdater(),
        courseProvider: courses,
        avatarProvider: MockAvatarProvider(),
        trialInfoProvider: MockTrialInfoProvider(),
      ),
      maxRemainingSteps: 4,
    )..setUserType(role);

    test('a teacher in a course goes to it too', () async {
      final nav = OnboardingNavigationController(
        initialStep: roleStep(_InvitedCourseProvider(), role: UserType.teacher),
      );
      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.step, isA<JoinedCourseOnboardingStep>());
    });

    test('Back to the role page and Next again stays on the course', () async {
      final step = roleStep(_InvitedCourseProvider());
      final nav = OnboardingNavigationController(initialStep: step);
      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.back(), isA<SuccessNavigationResult>());
      expect(nav.step, same(step));
      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.step, isA<JoinedCourseOnboardingStep>());
      expect(step.state.joinedRoomId, _InvitedCourseProvider.courseId);
    });

    test('the course this run joined wins over another', () async {
      final step = roleStep(_InvitedCourseProvider());
      step.state.setJoinedRoomId('!typed-code-course:test');
      final nav = OnboardingNavigationController(initialStep: step);
      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(step.state.joinedRoomId, '!typed-code-course:test');
    });

    test('a class link that fails still leads to the code page', () async {
      final courses = _FailedLinkInvitedProvider();
      final nav = OnboardingNavigationController(
        initialStep: roleStep(courses),
      );
      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.step, isA<CourseCodeOnboardingStep>());
    });

    test('goes from the role page to its course, with no code asked', () async {
      final courses = _InvitedCourseProvider();
      final step = roleStep(courses);
      final nav = OnboardingNavigationController(initialStep: step);

      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(nav.step, isA<JoinedCourseOnboardingStep>());
      expect(step.state.joinedRoomId, _InvitedCourseProvider.courseId);
      expect(courses.joins, 0);
    });

    test('a class link on this device is still joined first', () async {
      final courses = _LinkCourseProvider();
      final step = roleStep(courses);
      final nav = OnboardingNavigationController(initialStep: step);

      expect(await nav.forward(), isA<SuccessNavigationResult>());
      expect(courses.joins, 1);
      expect(step.state.joinedRoomId, isNot(_InvitedCourseProvider.courseId));
    });

    test('the app reads the course from the account\'s joined spaces', () {
      final courses = ClientCourseProvider(client: client);
      expect(courses.getJoinedCourseRoomId(), isNull);

      // A chat and a course invitation not yet accepted are not a course the
      // account is in.
      client.rooms.add(
        Room(id: '!chat:test', client: client, membership: Membership.join),
      );
      final invited = addCourse(client, id: '!invited:test', teaches: false)
        ..membership = Membership.invite;
      expect(courses.getJoinedCourseRoomId(), isNull);

      // A joined space with no course plan counts, and one with a plan
      // comes before it.
      final bare = Room(
        id: '!bare:test',
        client: client,
        membership: Membership.join,
      );
      bare.setState(
        Event(
          type: EventTypes.RoomCreate,
          content: {'type': RoomCreationTypes.mSpace},
          stateKey: '',
          senderId: client.userID!,
          eventId: '\$create-bare',
          originServerTs: DateTime(2026, 12),
          room: bare,
        ),
      );
      client.rooms.add(bare);
      expect(courses.getJoinedCourseRoomId(), bare.id);

      final course = addCourse(client, id: '!course:test', teaches: false);
      expect(courses.getJoinedCourseRoomId(), course.id);

      client.rooms
        ..remove(course)
        ..remove(bare)
        ..remove(invited)
        ..removeWhere((r) => r.id == '!chat:test');
    });
  });

  group('skipping the course request', () {
    CustomCourseOnboardingStep requestStep(TrialInfoProvider trial) =>
        CustomCourseOnboardingStep(
          client: client,
          state:
              OnboardingStateController(
                  accountUpdater: MockAccountUpdater(),
                  courseProvider: MockCourseProvider(),
                  avatarProvider: MockAvatarProvider(),
                  trialInfoProvider: trial,
                )
                ..setUserType(UserType.teacher)
                ..setBaseLanguage(
                  LanguageModel(langCode: 'en', displayName: 'English'),
                )
                ..setTargetLanguage(
                  LanguageModel(langCode: 'es', displayName: 'Spanish'),
                )
                ..setLanguageLevel(LanguageLevelTypeEnum.a2),
          maxRemainingSteps: 1,
        );

    test('leads to the trial page when it would show', () {
      expect(requestStep(_TrialShown()).skip(), isA<FreeTrialOnboardingStep>());
    });

    test('ends onboarding when there is no trial page', () {
      expect(requestStep(MockTrialInfoProvider()).skip(), isNull);
    });
  });
}

/// Fails only the [failCall]th profile save.
class _FailingUpdater implements AccountUpdater {
  _FailingUpdater({required this.failCall});

  final int failCall;
  int _calls = 0;

  @override
  Future<void> updateProfile(Profile Function(Profile) update) async {
    _calls++;
    if (_calls == failCall) throw Exception('save failed');
  }
}

/// An emailed invitation the server claimed at sign-up: the account is in the
/// course, and this device holds no link or code for it.
class _InvitedCourseProvider extends MockCourseProvider {
  static const courseId = '!invited-course:staging.pangea.chat';
  int joins = 0;

  @override
  String? getJoinedCourseRoomId() => courseId;

  @override
  Future<String> joinSpaceWithCode(String code) {
    joins++;
    return super.joinSpaceWithCode(code);
  }
}

/// In a course by invitation, with a class link on this device whose join
/// fails.
class _FailedLinkInvitedProvider extends _InvitedCourseProvider {
  String? _cachedCode = 'abc1234';

  @override
  String? getCachedJoinCode() => _cachedCode;

  @override
  Future<void> clearCachedJoinCode() async => _cachedCode = null;

  @override
  Future<String> joinSpaceWithCode(String code) =>
      throw Exception('join refused');
}

/// A class link's code waiting at the role page, dropped once onboarding
/// clears it, as the device's copy is.
class _LinkCourseProvider extends MockCourseProvider {
  String? _cachedCode = 'abc1234';
  int joins = 0;

  @override
  String? getCachedJoinCode() => _cachedCode;

  @override
  Future<void> clearCachedJoinCode() async => _cachedCode = null;

  @override
  Future<String> joinSpaceWithCode(String code) {
    joins++;
    return super.joinSpaceWithCode(code);
  }
}

class _TrialShown implements TrialInfoProvider {
  @override
  bool get shouldShowTrialPage => true;

  @override
  Future<void> setShowedTrialPage() async {}
  @override
  List<ProGift> get proGiftsToAnnounce => const [];

  @override
  Future<void> markProGiftsAnnounced(List<ProGift> gifts) async {}
}
