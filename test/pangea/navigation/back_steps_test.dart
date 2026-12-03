import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';

class _RunningSession extends Fake implements AnalyticsPracticeSessionModel {
  @override
  DateTime get startedAt => DateTime(2026);

  @override
  bool get isComplete => false;
}

/// Where Android's Back goes after the journeys a learner makes. Every move is
/// the location the app itself builds for that tap.
void main() {
  late BackSteps steps;
  late Uri at;

  void go(String location) => steps.moveTo(at = Uri.parse(location));

  /// Presses Back. Null means Back leaves the app.
  String? back() {
    final step = steps.back();
    if (step != null) at = step;
    return step?.toString();
  }

  // On a phone a section closes whatever else is open.
  void openSection(PanelToken section) => go(
    WorkspaceNav.setSection(at, section, keepRoom: false, clearRight: true),
  );
  void openChats() => openSection(const ChatsPanelToken());
  void openCourses() => openSection(const AddCoursePanelToken());

  RoomPanelToken chat(String id, {String? subpage}) =>
      RoomPanelToken(RoomTokenParam(id: id, subpage: subpage));
  void openChat(String id) =>
      go(WorkspaceNav.openExclusiveLeftRoom(at, chat(id)));
  void closeChat(String id) => go(WorkspaceNav.closeLeftRoom(at, chat(id)));

  setUp(() {
    steps = BackSteps();
    at = Uri.parse('/');
    steps.moveTo(at);
  });

  test('undoes one move at a time, and leaves the app from the map', () {
    openChats();
    openChat('!a');

    expect(back(), '/?left=chats');
    expect(back(), '/');
    expect(back(), isNull);
  });

  test('does not reopen a chat that was closed', () {
    openChats();
    openChat('!a');
    closeChat('!a');
    openCourses();

    expect(back(), '/?left=chats');
    expect(back(), '/');
    expect(back(), isNull);
  });

  test('does not reopen a chat that another one took the place of', () {
    openChats();
    openChat('!a');
    openChat('!b');
    closeChat('!b');

    expect(back(), '/');
  });

  test('leaves the app once World has closed everything', () {
    openChats();
    openCourses();
    go(WorkspaceNav.clearAll());

    expect(back(), isNull);
  });

  test('skips a place the learner went back to by hand', () {
    openChats();
    openCourses();
    openChats();

    expect(back(), '/');
  });

  test('returns a chat to its list after analytics opened over it', () {
    openChats();
    openChat('!a');
    // On a phone, opening analytics closes the list under the chat.
    go(WorkspaceNav.openAnalytics(at, closeSections: true));
    go(WorkspaceNav.setRight(at, const []));

    expect(back(), '/?left=chats');
  });

  test('does not reopen a panel that was closed beside another', () {
    go(WorkspaceNav.openAnalytics(at));
    go(WorkspaceNav.setSection(at, const ChatsPanelToken()));
    go(WorkspaceNav.setRight(at, const []));

    expect(back(), '/');
  });

  test('does not reopen a page that was opened without its panel', () {
    openChats();
    final details = chat('!a', subpage: 'details');
    go(WorkspaceNav.openExclusiveLeftRoom(at, details));
    go(WorkspaceNav.popPage(at, details));

    expect(back(), '/?left=chats');
  });

  test('undoes settings pages one by one', () {
    go(WorkspaceNav.openSettings(at));
    final menu = at.toString();
    go(WorkspaceNav.openSettings(at, page: 'security'));
    final security = at.toString();
    go(WorkspaceNav.openSettings(at, page: 'security/password'));

    expect(back(), security);
    expect(back(), menu);
    expect(back(), '/');
  });

  test('does not reopen a word that closed back to its list', () {
    go(WorkspaceNav.openAnalytics(at));
    go(WorkspaceNav.openConstructDetail(at, ConstructTypeEnum.vocab));
    go(WorkspaceNav.closeConstructDetail(at, ConstructTypeEnum.vocab));

    expect(back(), '/');
  });

  test('skips the word list while a practice session on it runs', () {
    go(WorkspaceNav.openAnalytics(at));
    final words = at.toString();
    go(WorkspaceNav.openPractice(at, ConstructTypeEnum.vocab));
    expect(back(), words);

    final practice = PracticeSessionHolder.instance;
    addTearDown(practice.end);
    go(WorkspaceNav.openPractice(at, ConstructTypeEnum.vocab));
    practice.claim(ConstructTypeEnum.vocab).sessionController.session =
        _RunningSession();
    expect(back(), '/');
  });

  test('never returns to a sign-in page', () {
    go('/home/login');
    go('/?left=chats');

    expect(back(), '/');
    expect(back(), isNull);
  });

  test('never returns to a location the app moved on from by itself', () {
    // A class link: joining replaces the coded page, then opens the course.
    go(PRoutes.joinWithCode('abc1234'));
    final codePage = WorkspaceNav.openAddCoursePage(
      at,
      AddCourseSubpageEnum.private,
    );
    steps.replaceWith(Uri.parse(codePage));
    go(WorkspaceNav.openCourse(Uri.parse(codePage), '!c'));

    expect(back(), codePage);
  });

  group('in a course', () {
    const card = '/?c=!c&left=course';

    void openCard() => go(
      WorkspaceNav.openCourseSection(
        at,
        '!c',
        keepRoom: false,
        clearRight: true,
      ),
    );

    test('does not reopen a session that closed back to the card', () {
      openCard();
      // The card from the course's bar is spelled differently in the location.
      go(WorkspaceNav.closeSection(at, const CoursePanelToken()));
      final bar = at.toString();
      go(WorkspaceNav.openCourseTab(at));
      go(WorkspaceNav.openCourseActivity('!c', 'act', fromCourseCard: true));
      go(WorkspaceNav.launchCourseActivity(at, '!c', 'act'));
      const session = RoomPanelToken(
        RoomTokenParam(id: '!s', fromCourseCard: true),
      );
      go(WorkspaceNav.setLeft(at, const [session]));
      go(WorkspaceNav.closeLeftRoom(at, session));

      expect(at.toString(), card);
      expect(back(), bar);
      expect(back(), '/');
    });

    test('does not reopen an activity that closed back to the full plan', () {
      openCard();
      go(
        WorkspaceNav.openCourseTab(
          at,
          tab: SpaceSettingsTabs.course,
          expanded: true,
        ),
      );
      final plan = at.toString();
      go(
        WorkspaceNav.openCourseActivity(
          '!c',
          'act',
          fromCoursePlan: true,
          fromCourseCard: true,
        ),
      );
      go(WorkspaceNav.dropActivityOverlay(at, reopenCourseCard: true));

      expect(at.toString(), plan);
      expect(back(), card);
      expect(back(), '/');
    });

    test('undoes opening the card beside a chat', () {
      openCard();
      openChat('!a');
      go(WorkspaceNav.closeSection(at, const CoursePanelToken()));
      final chatAlone = at.toString();
      go(WorkspaceNav.openCourseTab(at));

      expect(back(), chatAlone);
    });

    test('does not reopen an activity a notification opened', () {
      openChats();
      go(WorkspaceNav.openCourseActivity('!c', 'act'));
      go(WorkspaceNav.dropActivityOverlay(at, reopenCourseCard: true));

      expect(at.toString(), card);
      expect(back(), '/?left=chats');
    });

    test('returns from a session to its activity, past the way in', () {
      openCard();
      go(WorkspaceNav.openCourseActivity('!c', 'act', fromCourseCard: true));
      final activity = at.toString();

      // Starting one: the page that picks a role.
      go(WorkspaceNav.launchCourseActivity(at, '!c', 'act'));
      go(WorkspaceNav.openCourseSession(at, '!s'));
      expect(back(), activity);

      // Joining one from the list: the page that waits for players.
      go(WorkspaceNav.openActivitySession(at, 'act', '!s'));
      go(WorkspaceNav.openCourseSession(at, '!s'));
      expect(back(), activity);
    });

    test('returns to picking a role after looking at analytics', () {
      go(WorkspaceNav.launchCourseActivity(at, '!c', 'act'));
      final rolePicker = at.toString();
      go(WorkspaceNav.openAnalytics(at, closeSections: true));

      expect(back(), rolePicker);
    });

    test('does not reopen a session viewed from the join list', () {
      openCard();
      go(WorkspaceNav.openCourseActivity('!c', 'act', fromCourseCard: true));
      go(WorkspaceNav.openActivitySession(at, 'act', '!s'));
      go(WorkspaceNav.closeActivitySession(at, 'act'));

      expect(back(), card);
    });
  });
}
