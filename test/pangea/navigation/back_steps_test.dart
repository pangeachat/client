import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/back_steps.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/layouts/panel_allocator.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';

class _RunningSession extends Fake implements AnalyticsPracticeSessionModel {
  @override
  DateTime get startedAt => DateTime(2026);

  @override
  bool get isComplete => false;
}

/// Where Android's Back goes after the journeys a learner makes. Every move is
/// the location the app itself builds for that tap, shown as the workspace
/// shows it.
void main() {
  const phone = 400.0;
  const tablet = 1280.0;

  late BackSteps steps;
  late double width;
  late Uri at;

  /// The pages in view.
  late List<String> shown;

  bool isPhone() => !FluffyThemes.isColumnModeByWidth(width);

  void go(String location, {String? sessionOf}) {
    at = Uri.parse(location);
    final open = parseOpenPanels(at);
    final panels = [...open.left, ...open.right];
    final layout = PanelAllocator.allocate(
      viewport: width,
      isColumnMode: !isPhone(),
      left: [for (final panel in open.left) panel.type.def],
      right: [for (final panel in open.right) panel.type.def],
      railWidth: isPhone() ? 0 : WorkspaceShell.railGutter,
      clusterGutter: WorkspaceShell.clusterGutter,
      focusHint: recencyFocusHint(panels, steps.paneRecency),
    );
    final slots = [...layout.left, ...layout.right];
    final inView = [
      for (var i = 0; i < panels.length; i++)
        if (slots[i].vis == PanelVis.full) panels[i],
    ];
    shown = [for (final panel in inView) panel.encode()];
    steps.show(at, inView, sessionOf: sessionOf);
  }

  /// Presses Back. Null means Back leaves the app.
  String? back() {
    final step = steps.back()?.toString();
    if (step != null) go(step);
    return step;
  }

  // On a phone a section closes whatever else is open.
  void openSection(PanelToken section) => go(
    WorkspaceNav.setSection(
      at,
      section,
      keepRoom: !isPhone(),
      clearRight: isPhone(),
    ),
  );
  void openChats() => openSection(const ChatsPanelToken());
  void openCourses() => openSection(const AddCoursePanelToken());
  void openAnalytics([
    ProgressIndicatorEnum tab = ProgressIndicatorEnum.wordsUsed,
  ]) => go(
    WorkspaceNav.openAnalytics(at, subpage: tab, closeSections: isPhone()),
  );

  void openWord() {
    go(
      WorkspaceNav.openConstructDetail(
        at,
        ConstructTypeEnum.vocab,
        constructId: ConstructIdentifier(
          lemma: 'gato',
          type: ConstructTypeEnum.vocab,
          category: 'noun',
        ),
      ),
    );
    expect(shown.last, startsWith('vocab:'));
  }

  RoomPanelToken chat(String id, {String? subpage}) =>
      RoomPanelToken(RoomTokenParam(id: id, subpage: subpage));
  void openChat(String id) =>
      go(WorkspaceNav.openExclusiveLeftRoom(at, chat(id)));
  void closeChat(String id) => go(WorkspaceNav.closeLeftRoom(at, chat(id)));

  setUp(() {
    steps = BackSteps();
    width = phone;
    go('/');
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

  test('leaves the app once World has closed everything', () {
    openChats();
    go(WorkspaceNav.openCourse(at, '!c'));
    go(WorkspaceNav.clearAll());

    expect(back(), isNull);
  });

  test('returns to each place once', () {
    openChats();
    openCourses();
    openChats();

    expect(back(), '/?left=addcourse');
    expect(back(), '/');
    expect(back(), isNull);
  });

  test('shows the chat that analytics was opened over, not its list', () {
    openChats();
    openChat('!a');
    openAnalytics();
    expect(shown, ['analytics:vocab']);

    back();
    expect(shown, ['room:!a']);
    back();
    expect(shown, ['chats']);
  });

  test('returns a chat to its list after analytics was closed over it', () {
    openChats();
    openChat('!a');
    openAnalytics();
    go(WorkspaceNav.setRight(at, const []));

    expect(back(), '/?left=chats');
  });

  test('returns from a word to the chat it was opened from', () {
    openChats();
    openChat('!a');
    openWord();
    // The bar's Vocab closes the word, and the chat's list to make room.
    openAnalytics();

    back();
    expect(shown, ['room:!a']);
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
    openAnalytics();
    openWord();
    go(WorkspaceNav.closeConstructDetail(at, ConstructTypeEnum.vocab));

    expect(back(), '/');
  });

  test('shows a course list once, whatever its filters', () {
    openCourses();
    void browse({String? course}) => go(
      WorkspaceNav.openAddCoursePage(
        at,
        AddCourseSubpageEnum.browse,
        previewRoomId: course,
        initialLanguageFilter: course == null ? null : 'es',
      ),
    );
    browse();
    browse(course: '!c');
    // Its arrow keeps the filter.
    browse();

    expect(back(), '/?left=addcourse');
  });

  test('skips a page that the app moved on from by itself', () {
    // A class link: the page takes the code out of its location, joins the
    // course, then opens it.
    go(PRoutes.joinWithCode('abc1234'));
    steps.skipCurrent();
    go(WorkspaceNav.openAddCoursePage(at, AddCourseSubpageEnum.private));
    go(WorkspaceNav.openCourse(at, '!c'));

    expect(back(), '/');
  });

  group('while a practice session runs', () {
    final practice = PracticeSessionHolder.instance;
    tearDown(practice.end);

    void start(ConstructTypeEnum type) =>
        practice.claim(type).sessionController.session = _RunningSession();

    test('skips its words', () {
      openAnalytics();
      go(WorkspaceNav.openPractice(at, ConstructTypeEnum.vocab));
      start(ConstructTypeEnum.vocab);

      expect(back(), '/');
    });

    test('skips another practice page, which would end it', () {
      openAnalytics();
      go(WorkspaceNav.openPractice(at, ConstructTypeEnum.vocab));
      openAnalytics(ProgressIndicatorEnum.morphsUsed);
      go(WorkspaceNav.openPractice(at, ConstructTypeEnum.morph));
      start(ConstructTypeEnum.morph);

      back();
      expect(shown, ['analytics:vocab']);
    });
  });

  group('on a tablet', () {
    setUp(() => width = tablet);

    test('does not reopen a panel that was closed beside another', () {
      openAnalytics(ProgressIndicatorEnum.morphsUsed);
      openChats();
      openAnalytics();
      expect(shown, ['chats', 'analytics:vocab']);
      go(WorkspaceNav.setRight(at, const []));

      expect(back(), '/');
    });

    test('does not reopen a menu that was closed beside its page', () {
      go(WorkspaceNav.openSettings(at));
      go(WorkspaceNav.openSettings(at, page: 'security'));
      expect(shown, ['settings', 'settingspage:security']);
      go(WorkspaceNav.closeSettings(at));

      expect(back(), '/');
    });

    test('does not reopen a chat that was closed from another page of it', () {
      openChats();
      openChat('!a');
      openAnalytics();
      go(WorkspaceNav.openRoomById(at, '!a', subPage: 'search'));
      go(WorkspaceNav.openRoomById(at, '!a', event: r'$e'));
      go(WorkspaceNav.closeLeftRoom(at, parseOpenPanels(at).left.last));

      back();
      expect(shown, ['chats']);
    });

    test('undoes opening a panel that the chat was hiding', () {
      width = 900;
      go(WorkspaceNav.openRoomById(at, '!a'));
      openWord();
      final before = shown;
      openCourses();
      expect(shown, isNot(before));

      back();
      expect(shown, before);
    });

    test('turning it is not a move', () {
      openChats();
      openChat('!a');
      width = phone;
      go('$at');
      width = tablet;
      go('$at');

      expect(back(), '/?left=chats');
      expect(back(), '/');
    });
  });

  group('in a course', () {
    const card = '/?c=!c&left=course';

    void openCard() => go(
      WorkspaceNav.openCourseSection(
        at,
        '!c',
        keepRoom: !isPhone(),
        clearRight: isPhone(),
      ),
    );
    void openActivity({bool withVideo = false}) => go(
      WorkspaceNav.openCourseActivity(
        '!c',
        'act',
        autoplay: withVideo,
        fromCourseCard: true,
      ),
    );
    const session = RoomPanelToken(
      RoomTokenParam(id: '!s', fromCourseCard: true),
    );
    void openSession() =>
        go(WorkspaceNav.setLeft(at, const [session]), sessionOf: 'act');

    // The activity would open its running session again at once.
    test('returns from a session to where its activity was opened', () {
      openCard();
      openActivity();
      go(WorkspaceNav.launchCourseActivity(at, '!c', 'act'));
      openSession();

      expect(back(), card);
    });

    test('shows a session once, after its notification opened it again', () {
      openCard();
      openActivity();
      openSession();
      go(WorkspaceNav.openRoomById(at, '!s'), sessionOf: 'act');

      expect(back(), card);
    });

    test('returns from another chat to the activity', () {
      openCard();
      openActivity();
      go(WorkspaceNav.openRoomById(at, '!a'));

      back();
      expect(shown, ['activity:act.c']);
    });

    test('returns to picking a role after looking at analytics', () {
      openCard();
      openActivity();
      go(WorkspaceNav.launchCourseActivity(at, '!c', 'act'));
      final rolePicker = at.toString();
      openAnalytics();

      expect(back(), rolePicker);
    });

    test('does not reopen a session that closed back to the card', () {
      openCard();
      openActivity();
      openSession();
      go(WorkspaceNav.closeLeftRoom(at, session));

      expect(at.toString(), card);
      expect(back(), '/');
    });

    test('does not reopen a session viewed from the join list', () {
      openCard();
      openActivity(withVideo: true);
      go(WorkspaceNav.openActivitySession(at, 'act', '!s'));
      go(WorkspaceNav.closeActivitySession(at, 'act'));

      expect(back(), card);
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

    test('shows the card once, after its full plan closed', () {
      openCard();
      go(
        WorkspaceNav.openCourseTab(
          at,
          tab: SpaceSettingsTabs.course,
          expanded: true,
        ),
      );
      go(WorkspaceNav.popPage(at, parseOpenPanels(at).left.single));

      expect(back(), '/');
    });

    test('returns from another course to the activity', () {
      openCard();
      openActivity();
      go(WorkspaceNav.openCourse(at, '!d'));

      back();
      expect(shown, ['activity:act.c']);
    });

    test('returns to one course after another was collapsed', () {
      width = tablet;
      openCard();
      go(WorkspaceNav.openCourse(at, '!d'));
      go(WorkspaceNav.closeSection(at, parseOpenPanels(at).left.single));
      expect(shown, isEmpty);

      expect(back(), card);
    });

    test('does not reopen a panel that was open before the course', () {
      width = tablet;
      go(WorkspaceNav.openSettings(at));
      openCard();
      go(WorkspaceNav.closeSettings(at));

      expect(back(), '/');
    });

    test('does not reopen an activity a notification opened', () {
      openChats();
      go(WorkspaceNav.openCourseActivity('!c', 'act'));
      go(WorkspaceNav.dropActivityOverlay(at, reopenCourseCard: true));

      expect(at.toString(), card);
      expect(back(), '/?left=chats');
    });
  });
}
