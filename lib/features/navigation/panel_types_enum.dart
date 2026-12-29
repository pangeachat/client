import 'package:collection/collection.dart';

import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/navigation/panel_registry.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';

/// Every panel the workspace can open, one value per token type.
///
/// A new surface is a new entry here, not a new rule. Each value has a
/// `PanelToken` subclass (`panel_token.dart`), optionally carrying a
/// `TokenParam` subclass (`token_params/`) that parses the subpages and extra
/// fields the panel needs to render, and a `PanelDef` in `panel_registry.dart`
/// that says where and how the panel renders. The parser, the fold and the
/// single-column focus then treat it like every other panel.
enum PanelTypesEnum {
  chats,
  newprivatechat,
  archive,
  archivedroom,
  room,
  session,
  activity,
  course,
  coursepage,
  addcourse,
  addcoursepage,
  settings,
  settingspage,
  analytics,
  vocab,
  grammar,
  objective,
  review,
  practice;

  static const Set<PanelTypesEnum> _roomPanels = {
    PanelTypesEnum.room,
    PanelTypesEnum.session,
    PanelTypesEnum.archivedroom,
  };

  static const Set<PanelTypesEnum> _analyticsPanels = {
    PanelTypesEnum.analytics,
    PanelTypesEnum.vocab,
    PanelTypesEnum.grammar,
    PanelTypesEnum.objective,
    PanelTypesEnum.practice,
    PanelTypesEnum.review,
  };

  static const Set<PanelTypesEnum> _nonPracticeAnalyticsPanels = {
    PanelTypesEnum.analytics,
    PanelTypesEnum.vocab,
    PanelTypesEnum.grammar,
    PanelTypesEnum.objective,
  };

  static const Set<PanelTypesEnum> _settingsPanels = {
    PanelTypesEnum.settings,
    PanelTypesEnum.settingspage,
  };

  static const Set<PanelTypesEnum> _addCoursePanels = {
    PanelTypesEnum.addcourse,
    PanelTypesEnum.addcoursepage,
  };

  static const Set<PanelTypesEnum> _coursePanels = {
    PanelTypesEnum.course,
    PanelTypesEnum.coursepage,
  };

  static const Set<PanelTypesEnum> _courseRelatedPanels = {
    ..._coursePanels,
    ..._addCoursePanels,
  };

  static const Set<PanelTypesEnum> _leftChatListPanels = {
    PanelTypesEnum.chats,
    PanelTypesEnum.archive,
  };

  static const Set<PanelTypesEnum> _leftChatPanels = {
    PanelTypesEnum.room,
    PanelTypesEnum.archivedroom,
  };

  bool get isRoomPanel => _roomPanels.contains(this);

  bool get isAnalyticsPanel => _analyticsPanels.contains(this);

  /// Non-practice analytics panel (lists of constructs, saved
  /// activity sessions, level details, and construct details pages)
  bool get isNonPracticeAnalyticsPanel =>
      _nonPracticeAnalyticsPanels.contains(this);

  bool get isSettingsPanel => _settingsPanels.contains(this);

  /// The Courses hub family (the hub + its add-course flow pages) — the
  /// Courses rail item's OWN surface, as opposed to a specific course's.
  bool get isAddCoursePanel => _addCoursePanels.contains(this);

  bool get isCoursePanel => _coursePanels.contains(this);

  /// Used to determine if "courses" AppSection should be highlighted in navigation bar
  bool get isCourseRelated => _courseRelatedPanels.contains(this);

  /// Used to determine if "chats" AppSection should be highlighted in navigation bar
  bool get isLeftChatList => _leftChatListPanels.contains(this);

  /// Used to determine if "chats" AppSection should be highlighted in navigation bar
  /// (Secondary to 'courses' section)
  bool get isLeftChat => _leftChatPanels.contains(this);

  /// Courses hub, the course family, the activity plan), as opposed to live
  /// CONTENT (a `room`/`session` conversation). On a single column, a section
  /// and a right panel are peers in the same visual slot, so opening one
  /// closes the other ([setRight]'s / [setSection]'s narrow flags) — while a
  /// live room persists under a right panel (the chat-header avatar loop:
  /// chat → analytics → X → back to the conversation). See
  /// `routing.instructions.md` → Single-column bottom nav.
  bool get isLeftSection =>
      isLeftChatList || isCourseRelated || this == PanelTypesEnum.activity;

  // Narrow chrome (routing.instructions.md → Single-column bottom nav): the
  // section surfaces — the chat list, the Courses/add-course hub, the course
  // family (card + coursepage detail), and the ACTIVITY PLAN (a sheet resting
  // low, minimized, with the camera on its pin — the Google Maps UX) — ride the
  // nav widget's expandable CAVITY over the map. Only a live chat (a room or a
  // launched session) and the right panels render full-screen over the chrome.
  // The left-panel loop skips the cavity index so it is not also drawn
  // full-screen.
  bool get isCavity => isLeftSection;

  bool get shouldDropOnOpenCourse =>
      isCourseRelated || this == PanelTypesEnum.activity;

  bool get defaultCavityToPeek => {PanelTypesEnum.course}.contains(this);

  /// The panel has a rest FLOOR instead of a close: it is never dismissed,
  /// only moved between two states, so its single affordance is the
  /// expand/collapse chevron rather than an X or a back arrow (#8816;
  /// routing.instructions.md -> Closing a panel). True on BOTH form factors —
  /// the floor is the nav cavity's collapsed peek on narrow and the course
  /// context bar on wide, and either way the course never leaves the screen.
  bool get hasCavityFloor => this == PanelTypesEnum.course;

  // The add-course subpages (start my own / browse public / enter a code)
  // open at FULL height: they show list/form content unrelated to the map
  // behind them, so a half-open sheet only de-emphasizes what the learner
  // navigated here for (#8659). Exception: the single-course PREVIEW those
  // lists push — the shell overrides this so it rests low over the scoped
  // map (#7826).
  bool get defaultCavityToFull => {PanelTypesEnum.addcoursepage}.contains(this);

  // Which rail item's OWN surface the cavity hosts, for the widget's
  // tap-the-active-item toggle. A course sheet / activity plan is neither
  // rail section's surface — the Courses tap must then navigate to the hub
  // instead of toggling (#7537).
  AppSection? get cavitySection {
    if (isLeftChatList) return AppSection.chats;
    if (isAddCoursePanel) return AppSection.courses;
    return null;
  }

  bool get requireParam => {
    PanelTypesEnum.room,
    PanelTypesEnum.session,
    PanelTypesEnum.archivedroom,
    PanelTypesEnum.activity,
    PanelTypesEnum.coursepage,
    PanelTypesEnum.settingspage,
    PanelTypesEnum.analytics,
    PanelTypesEnum.vocab,
    PanelTypesEnum.grammar,
    PanelTypesEnum.objective,
    PanelTypesEnum.practice,
    PanelTypesEnum.addcoursepage,
  }.contains(this);

  PanelDef get def => switch (this) {
    PanelTypesEnum.chats => ChatsPanelDef(),
    PanelTypesEnum.room => RoomPanelDef(),
    PanelTypesEnum.session => SessionPanelDef(),
    PanelTypesEnum.activity => ActivityPanelDef(),
    PanelTypesEnum.course => CoursePanelDef(),
    PanelTypesEnum.coursepage => CoursePagePanelDef(),
    PanelTypesEnum.addcourse => AddCoursePanelDef(),
    PanelTypesEnum.addcoursepage => AddCoursePagePanelDef(),
    PanelTypesEnum.settings => SettingsPanelDef(),
    PanelTypesEnum.settingspage => SettingsPagePanelDef(),
    PanelTypesEnum.analytics => AnalyticsPanelDef(),
    PanelTypesEnum.vocab => VocabPanelDef(),
    PanelTypesEnum.grammar => GrammarPanelDef(),
    PanelTypesEnum.objective => ObjectivePanelDef(),
    PanelTypesEnum.review => ReviewPanelDef(),
    PanelTypesEnum.practice => PracticePanelDef(),
    PanelTypesEnum.newprivatechat => NewPrivateChatPanelDef(),
    PanelTypesEnum.archive => ArchivePanelDef(),
    PanelTypesEnum.archivedroom => ArchivedRoomPanelDef(),
  };

  /// The panel's user-facing name — what its semantic group announces as
  /// (#8729, every workspace panel is one named group). Beside
  /// [closeButtonLabel] so the group name and its "Close X" cannot drift
  /// apart.
  String displayName(L10n l10n) {
    switch (this) {
      case PanelTypesEnum.chats:
        return l10n.chats;
      case PanelTypesEnum.newprivatechat:
        // Matches the panel's visible header title.
        return l10n.newDirectMessage;
      case PanelTypesEnum.archive:
        return l10n.archive;
      case PanelTypesEnum.archivedroom:
        return l10n.archivedChat;
      case PanelTypesEnum.room:
        return l10n.chat;
      case PanelTypesEnum.session:
      case PanelTypesEnum.review:
        return l10n.activityReview;
      case PanelTypesEnum.activity:
        return l10n.activityPanel;
      case PanelTypesEnum.course:
        return l10n.course;
      case PanelTypesEnum.coursepage:
        return l10n.coursePage;
      case PanelTypesEnum.addcourse:
        // The hub's visible header title is "Courses", not "Add a course".
        return l10n.courses;
      case PanelTypesEnum.addcoursepage:
        return l10n.addCourse;
      case PanelTypesEnum.settings:
      case PanelTypesEnum.settingspage:
        return l10n.settings;
      case PanelTypesEnum.analytics:
        return l10n.stats;
      case PanelTypesEnum.vocab:
        return l10n.vocab;
      case PanelTypesEnum.grammar:
        return l10n.grammar;
      case PanelTypesEnum.objective:
        return CanDoTerm.singular;
      case PanelTypesEnum.practice:
        return l10n.practice;
    }
  }

  String closeButtonLabel(L10n l10n, {String? named}) {
    if (named != null && named.isNotEmpty) return l10n.closeNamed(named);
    switch (this) {
      case PanelTypesEnum.chats:
        return l10n.closeChats;
      case PanelTypesEnum.room:
        return l10n.closeChat;
      case PanelTypesEnum.session:
        return l10n.closeSession;
      case PanelTypesEnum.course:
        return l10n.closeCourse;
      case PanelTypesEnum.coursepage:
        return l10n.closeCoursePage;
      case PanelTypesEnum.addcourse:
        return l10n.closeAddCourse;
      case PanelTypesEnum.addcoursepage:
        return l10n.closeAddCoursePage;
      case PanelTypesEnum.analytics:
        return l10n.closeAnalytics;
      case PanelTypesEnum.vocab:
        return l10n.closeVocabulary;
      case PanelTypesEnum.grammar:
        return l10n.closeGrammar;
      case PanelTypesEnum.objective:
        return l10n.closeNamed(displayName(l10n));
      case PanelTypesEnum.practice:
        return l10n.closePractice;
      case PanelTypesEnum.settings:
        return l10n.closeSettings;
      case PanelTypesEnum.archive:
        return l10n.closeArchive;
      default:
        return l10n.close;
    }
  }

  static PanelTypesEnum? fromString(String value) =>
      PanelTypesEnum.values.firstWhereOrNull((v) => v.name == value);
}
