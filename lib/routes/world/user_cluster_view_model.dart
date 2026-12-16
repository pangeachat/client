import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/panel_entry_intent.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

abstract class UserClusterViewModel {
  ValueNotifier<Uri?> get avatarUrl;

  ValueNotifier<String?> get displayName;

  Stream<LevelUpdate> get levelUpdates;

  Stream<LanguageUpdate> get languageStream;

  Stream<AnalyticsStreamUpdate> get constructUpdateStream;

  Stream<void> get starsUpdateStream;

  bool get isAnalyticsInitializing;

  LanguageModel? get userL2;

  int get starsEarned;

  /// The star count is still on its way — the shared progression hasn't
  /// resolved from loaded outlines, or the XP it counts is being read — so
  /// the tracker shows a loading state rather than zero (#9559).
  bool get starsLoading;

  int get numVocabConstructs;

  int get numGrammarConstruct;

  DerivedAnalyticsDataModel? get cachedDerivedAnalyticsData;

  Future<DerivedAnalyticsDataModel> get derivedAnalyticsData;

  void reloadProfile();

  void openAnalytics(BuildContext context, AnalyticsPanelTab tab);

  void openAnalyticsSummary(BuildContext context);

  void openProfile(BuildContext context);

  void openLevel(BuildContext context);

  void openLearningSettings(BuildContext context);

  void dispose();
}

class WorldUserClusterViewModel implements UserClusterViewModel {
  final AnalyticsDataService analyticsService;
  final Client client;

  final ValueNotifier<Uri?> _avatarUrl = ValueNotifier(null);
  final ValueNotifier<String?> _displayName = ValueNotifier(null);

  late final Stream<LevelUpdate> _levelUpdates;
  late final StreamSubscription<String> _ownProfileUpdates;

  /// How long the own-profile update stream must stay quiet before the
  /// signals that piled up during a burst are honored with one fetch.
  final Duration profileRefreshQuietPeriod;

  static const Duration defaultProfileRefreshQuietPeriod = Duration(seconds: 1);

  WorldUserClusterViewModel({
    required this.analyticsService,
    required this.client,
    this.profileRefreshQuietPeriod = defaultProfileRefreshQuietPeriod,
  }) {
    _levelUpdates = analyticsService.updateDispatcher.levelUpdateStream.stream
        .where(
          (_) => MatrixState
              .pangeaController
              .subscriptionController
              .showSubscriptionGatedContent,
        );
    ActivityPlanRepo.instance.addListener(_onPlanHydrate);
    // A star is a completed Mission (#9436), read from the shared progression
    // the map and the course panel resolve; recount when it changes.
    QuestObjectivesLoader.sharedProgression.addListener(_onProgression);
    // The star count shows a loading state while the XP it counts is read.
    MissionXpCache.instance.addListener(_onProgression);
    // The cluster outlives the profile page that changes the avatar, so it
    // relies on the change being announced: by the page's own write
    // (OwnProfileClientExtension) and by the member events sync raises (#8330).
    _ownProfileUpdates = client.onUserProfileUpdate.stream
        .where((userId) => userId == client.userID)
        .listen((_) => _onOwnProfileUpdate());
  }

  final StreamController<void> _planHydrationStream =
      StreamController.broadcast();

  void _onPlanHydrate() => _planHydrationStream.add(null);

  final StreamController<void> _progressionStream =
      StreamController.broadcast();

  void _onProgression() => _progressionStream.add(null);

  bool _profileLoaded = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    ActivityPlanRepo.instance.removeListener(_onPlanHydrate);
    QuestObjectivesLoader.sharedProgression.removeListener(_onProgression);
    MissionXpCache.instance.removeListener(_onProgression);
    _ownProfileUpdates.cancel();
    _profileRefreshQuietTimer?.cancel();
    _planHydrationStream.close();
    _progressionStream.close();
    _avatarUrl.dispose();
    _displayName.dispose();
  }

  @override
  ValueNotifier<Uri?> get avatarUrl => _avatarUrl;

  @override
  ValueNotifier<String?> get displayName => _displayName;

  @override
  Stream<LevelUpdate> get levelUpdates => _levelUpdates;

  @override
  Stream<LanguageUpdate> get languageStream =>
      MatrixState.pangeaController.userController.languageStream.stream;

  @override
  Stream<AnalyticsStreamUpdate> get constructUpdateStream =>
      analyticsService.updateDispatcher.constructUpdateStream.stream;

  // A stable stream instance (not a getter building a new merge per access),
  // so a StreamBuilder reading it across rebuilds keeps one subscription
  // instead of resubscribing every frame.
  @override
  late final Stream<void> starsUpdateStream = StreamGroup.mergeBroadcast([
    client.onRoomState.stream.where(
      // Stars bank when the session saves (archived_at on the role state), so
      // the counter listens for role-state changes as well as live awards.
      (e) =>
          e.state.type == PangeaEventTypes.orchestratorAwardedGoals ||
          e.state.type == PangeaEventTypes.activityRole,
    ),
    // Course language is read off the course room's plan state; a plan
    // landing may change which courses count.
    _planHydrationStream.stream,
    _progressionStream.stream,
  ]);

  @override
  bool get isAnalyticsInitializing => analyticsService.isInitializing;

  @override
  LanguageModel? get userL2 =>
      MatrixState.pangeaController.userController.userL2;

  /// Stars are completed Missions (#9436), counted once per Mission across
  /// the JOINED courses in the learner's target language — never a course
  /// the map is only previewing (#9559). A course with no language recorded
  /// counts, the same fallback a chat's member cards use.
  @override
  int get starsEarned {
    final userL2 = this.userL2;
    if (userL2 == null) return 0;
    return QuestObjectivesLoader.sharedProgression.value
        .completedMissionIds(inScope: _joinedInTargetLanguage)
        .length;
  }

  bool _joinedInTargetLanguage(String courseId) {
    final course = client.getRoomById(courseId);
    return course != null &&
        course.membership == Membership.join &&
        CourseLanguageScope.courseInTargetLanguage(course);
  }

  @override
  bool get starsLoading =>
      !QuestObjectivesLoader.sharedProgressionReady ||
      MissionXpCache.instance.loading;

  @override
  int get numVocabConstructs =>
      analyticsService.numConstructs(ConstructTypeEnum.vocab);

  @override
  int get numGrammarConstruct =>
      analyticsService.numConstructs(ConstructTypeEnum.morph);

  @override
  DerivedAnalyticsDataModel? get cachedDerivedAnalyticsData {
    final l2 = userL2;
    return l2 == null
        ? null
        : analyticsService.cachedDerivedDataFor(l2.langCodeShort);
  }

  @override
  Future<DerivedAnalyticsDataModel> get derivedAnalyticsData {
    final l2 = userL2;
    return l2 != null
        ? analyticsService.derivedData(l2.langCodeShort)
        : Future.value(DerivedAnalyticsDataModel());
  }

  bool _closeSections(BuildContext context) =>
      !FluffyThemes.isColumnMode(context);

  @override
  void reloadProfile() {
    if (_profileLoaded) return;
    _profileLoaded = true;
    _loadProfile();
  }

  /// While [type] has a live practice session, its analytics is off-limits (no
  /// peeking at definitions mid-exercise) — the tap resumes the session
  /// instead. See routing.instructions.md § Practice is a persistent
  /// background session.
  /// Every cluster open arms the panel-entry claim before navigating, so the
  /// panel that mounts moves keyboard focus off the pressed button and onto
  /// its first control (routing.instructions.md, "Every panel is a named
  /// group to assistive tech").
  void _open(BuildContext context, String location) {
    PanelEntryIntent.instance.arm();
    context.go(location);
  }

  bool _resumePracticeInsteadOfAnalytics(
    BuildContext context,
    ConstructTypeEnum type,
  ) {
    if (!PracticeSessionHolder.instance.blocksAnalytics(type)) return false;
    _open(
      context,
      // With the session's scope, or the panel claims an unscoped session
      // and replaces the live one.
      WorkspaceNav.openPractice(
        GoRouterState.of(context).uri,
        type,
        missionId: PracticeSessionHolder.instance.liveMissionId,
        activityRoomId: PracticeSessionHolder.instance.liveActivityRoomId,
      ),
    );
    return true;
  }

  @override
  void openAnalytics(BuildContext context, AnalyticsPanelTab tab) {
    final constructType = switch (tab) {
      AnalyticsPanelTab.vocab => ConstructTypeEnum.vocab,
      AnalyticsPanelTab.grammar => ConstructTypeEnum.morph,
      AnalyticsPanelTab.sessions => null,
    };
    if (constructType != null &&
        _resumePracticeInsteadOfAnalytics(context, constructType)) {
      return;
    }

    _open(
      context,
      WorkspaceNav.openAnalytics(
        GoRouterState.of(context).uri,
        subpage: tab.indicator,
        closeSections: _closeSections(context),
      ),
    );
  }

  @override
  void openAnalyticsSummary(BuildContext context) {
    // The summary opens on the vocab tab, so a live vocab session blocks it.
    if (_resumePracticeInsteadOfAnalytics(context, ConstructTypeEnum.vocab)) {
      return;
    }

    _open(
      context,
      WorkspaceNav.setRight(GoRouterState.of(context).uri, [
        AnalyticsPanelToken(
          AnalyticsTokenParam(subpage: ProgressIndicatorEnum.wordsUsed),
        ),
      ], closeSections: _closeSections(context)),
    );
  }

  @override
  void openProfile(BuildContext context) => _open(
    context,
    WorkspaceNav.openSettings(
      GoRouterState.of(context).uri,
      closeSections: _closeSections(context),
    ),
  );

  @override
  void openLevel(BuildContext context) => _open(
    context,
    WorkspaceNav.openAnalytics(
      GoRouterState.of(context).uri,
      subpage: ProgressIndicatorEnum.level,
      closeSections: _closeSections(context),
    ),
  );

  @override
  void openLearningSettings(BuildContext context) => _open(
    context,
    WorkspaceNav.openSettings(
      GoRouterState.of(context).uri,
      page: 'learning',
      closeSections: _closeSections(context),
      // The flag is a shortcut straight to learning settings, not a drill-in
      // from the menu, so it opens that page alone (#7961).
      seatMenu: false,
    ),
  );

  bool _loadingProfile = false;

  /// A signal not yet honored with a fetch: it landed while one was in flight
  /// (that fetch may predate the change it announces) or inside a burst.
  bool _profileRefreshPending = false;
  Timer? _profileRefreshQuietTimer;

  /// One avatar edit rewrites the member event in every joined room, so the
  /// update stream arrives as a burst spread over the sync that carries it —
  /// one fetch per signal is a request storm for an account in many rooms.
  /// The first signal fetches at once (a local edit shows immediately); the
  /// rest fold into a single trailing fetch once the stream has been quiet for
  /// [profileRefreshQuietPeriod] (#8330).
  void _onOwnProfileUpdate() {
    if (_profileRefreshQuietTimer == null && !_loadingProfile) {
      _loadProfile(fromServer: true);
    } else {
      _profileRefreshPending = true;
    }
    _profileRefreshQuietTimer?.cancel();
    _profileRefreshQuietTimer = Timer(profileRefreshQuietPeriod, () {
      _profileRefreshQuietTimer = null;
      _flushPendingProfileRefresh();
    });
  }

  /// Honors a pending signal once nothing stands in the way — the burst has
  /// gone quiet and no fetch is in flight. Called from both ends: when the
  /// quiet timer fires and when a fetch completes.
  void _flushPendingProfileRefresh() {
    if (!_profileRefreshPending ||
        _loadingProfile ||
        _profileRefreshQuietTimer != null) {
      return;
    }
    _profileRefreshPending = false;
    _loadProfile(fromServer: true);
  }

  /// Loads the own profile into [avatarUrl] / [displayName]. The initial load
  /// takes the SDK's cached profile; [fromServer] skips the cache, which the
  /// SDK refreshes with whatever the last fetch saw — an update signal must
  /// not be answered from it.
  Future<void> _loadProfile({bool fromServer = false}) async {
    // A deferred fetch can fire after sign-out: the signal landed while
    // signed in and the quiet timer outlived the session (#9060). A client
    // with no user id has no profile to load.
    final userId = client.userID;
    if (_disposed || userId == null) return;
    if (_loadingProfile) {
      _profileRefreshPending = true;
      return;
    }
    _loadingProfile = true;
    try {
      // Swallows network failures itself (the SDK answers from its cache, or
      // with an empty profile), so the avatar falls back to the initial.
      final profile = fromServer
          ? await client.getProfileFromUserId(
              userId,
              maxCacheAge: Duration.zero,
            )
          : await client.fetchOwnProfile();
      if (_disposed) return;
      _avatarUrl.value = profile.avatarUrl;
      _displayName.value = profile.displayName;
    } finally {
      _loadingProfile = false;
      _flushPendingProfileRefresh();
    }
  }
}
