import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/bot/bot_client_extension.dart';
import 'package:fluffychat/features/connection_status/network_help_repo.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/keyboards/keyboard_prompt_local_store.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/notifications/notifications_client_extension.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/pangea_push_rules_extension.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/pangea/extensions/local_store_check_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../utils/firebase_analytics.dart';

class PangeaController {
  ///pangeaControllers
  late UserController userController;
  late SubscriptionController subscriptionController;

  ///store Services
  final pLanguageStore = PLanguageStore();

  StreamSubscription? _languageSubscription;
  StreamSubscription? _settingsSubscription;
  StreamSubscription? _joinSpaceSubscription;
  StreamSubscription? _analyticsRoomMuteSubscription;

  ///Matrix Variables
  final MatrixState matrixState;

  PangeaController({required this.matrixState}) {
    userController = UserController();
    subscriptionController = SubscriptionController();
    PAuthGaurd.pController = this;
    _registerSubscriptions();
  }

  /// Initializes various controllers and settings.
  /// While many of these functions are asynchronous, they are not awaited here,
  /// because of order of execution does not matter,
  /// and running them at the same times speeds them up.
  void initControllers(String? userID) {
    _initAnalytics();
    subscriptionController.initialize(userID);
    matrixState.client.setPangeaPushRules();
    _reloadIfLocalStoreIncomplete();
    TtsController.setAvailableLanguages();
    ObservedKeyboardStore.initialize();
    KeyboardPromptDismissalStore.initialize();
  }

  /// See [LocalStoreCheckExtension.reloadIfLocalStoreIncomplete] (#10070).
  ///
  /// Web only: there every tab shares one copy of the account, which is how
  /// it loses parts. Elsewhere the reload would only cost a full sync.
  Future<void> _reloadIfLocalStoreIncomplete() async {
    if (!kIsWeb) return;
    try {
      await matrixState.client.reloadIfLocalStoreIncomplete();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> _onLogin(BuildContext context, String? userID) async {
    initControllers(userID);
    _registerSubscriptions();

    // Re-apply the locale now the profile is loaded for THIS account. This
    // used to set L1 unconditionally, which ignored the "show the app in the
    // language I'm learning" toggle; it must go through the toggle-aware
    // resolver instead. It cannot be dropped altogether, though — the only
    // other calls happen at app start, and neither profile stream emits on
    // login (the sync's profile matches the one initialize() just cached), so
    // a logout/login left the locale wherever _onLogout's null put it (#8509).
    userController.reinitialize().then((_) {
      matrixState.setAppLanguage();
      GrammarConstructsProvider.fetchFeaturesAndTags();
    });

    subscriptionController.reinitialize(userID);

    final client = matrixState.client;
    if (client.prevBatch == null) {
      await client.onSync.stream.first;
    }

    // Determine user_type: "teacher" if admin of a course with 7+ members
    final isTeacher = client.rooms.any(
      (r) =>
          r.isSpace &&
          r.isRoomAdmin &&
          (r.summary.mJoinedMemberCount ?? 0) >= 7,
    );
    GoogleAnalytics.setUserProperties(
      targetLanguage: userController.profile.userSettings.targetLanguage ?? '',
      sourceLanguage: userController.profile.userSettings.sourceLanguage ?? '',
      userType: isTeacher ? 'teacher' : 'learner',
      cefrLevel: userController.profile.userSettings.cefrLevel.string,
    );

    try {
      await client.migrateLegacyEmailSetting();
      await client.syncEmailPushers();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  void _onLogout(BuildContext context) {
    userController.clear();
    // The practice holder is a global singleton, so a session left running by
    // the account logging out would otherwise resume — timer and all — under
    // the next account (#8617).
    PracticeSessionHolder.instance.end();
    // Same for the discovered-session previews: the map colours its pins from
    // this process-wide cache, so the account logging out would otherwise paint
    // its coursemates' sessions onto the next account's map until that
    // account's first discovery pass — which never runs while it has no course
    // (#8895).
    DiscoveredSessionsCache.instance.clear();
    // And the Mission XP cache: the next account's surfaces would show this
    // one's XP and records, and its progress record would be written from them
    // (#9681).
    MissionXpCache.instance.clear();
    // And the activity plans it was still waiting for.
    ActivityPlanRepo.instance.onSignOut();
    // And the help-request limit is one a day per account, so the next
    // account can ask for help with a filtered network (#9592).
    unawaited(NetworkHelpRepo.onSignOut());
    // A seat approval the account logging out was waiting on would otherwise
    // hide the next account's trial offer until it expires.
    SpaceCodeRepo.setSeatApprovalPending(false);
    _languageSubscription?.cancel();
    _settingsSubscription?.cancel();
    _joinSpaceSubscription?.cancel();
    _analyticsRoomMuteSubscription?.cancel();
    _languageSubscription = null;
    _settingsSubscription = null;
    _joinSpaceSubscription = null;
    _analyticsRoomMuteSubscription = null;

    GoogleAnalytics.logout();
    _clearCache();
    Provider.of<LocaleProvider>(context, listen: false).setLocale(null);
  }

  Future<void> handleLoginStateChange(
    LoginState state,
    String? userID,
    BuildContext context,
  ) async {
    switch (state) {
      case LoginState.loggedOut:
      case LoginState.softLoggedOut:
        GoogleAnalytics.cancelPendingLogin();
        _onLogout(context);
        await GoogleAnalytics.analyticsUserUpdate(null);
        break;
      case LoginState.loggedIn:
        await GoogleAnalytics.analyticsUserUpdate(userID);
        GoogleAnalytics.login();
        await _onLogin(context, userID);
        break;
    }

    Sentry.configureScope(
      (scope) => scope.setUser(SentryUser(id: userID, name: userID)),
    );
  }

  /// Profile side effects (the bot's options, the public profile) are run from
  /// here rather than from [UserController], which stays about the data.
  void _registerSubscriptions() {
    _languageSubscription?.cancel();
    _languageSubscription = userController.languageStream.stream.listen(
      _onLanguageUpdate,
    );

    _settingsSubscription?.cancel();
    _settingsSubscription = userController.settingsUpdateStream.stream.listen((
      update,
    ) async {
      // Every path that writes the level — onboarding's picker, learning
      // settings, the bot dialog, a course join — lands here, so this is the
      // one place the analytics mirror can't drift from the profile.
      GoogleAnalytics.setUserProperties(
        targetLanguage: update.userSettings.targetLanguage ?? '',
        sourceLanguage: update.userSettings.sourceLanguage ?? '',
        cefrLevel: update.userSettings.cefrLevel.string,
      );
      await matrixState.client.updateBotOptions(update.userSettings);
      await userController.updatePublicProfile();
    });

    _joinSpaceSubscription?.cancel();
    _joinSpaceSubscription ??= matrixState.client.onSync.stream
        .where(matrixState.client.isJoinSpaceSyncUpdate)
        .listen((_) => matrixState.client.addAnalyticsRoomsToSpaces());

    _analyticsRoomMuteSubscription?.cancel();
    _analyticsRoomMuteSubscription = matrixState.client.onSync.stream
        .where(matrixState.client.isNewAnalyticsRoomSyncUpdate)
        .listen((_) => matrixState.client.setPangeaPushRules());
  }

  Future<void> _clearCache({List<String> exclude = const []}) async {
    final List<Future<void>> futures = [];

    for (final key in _storageKeys) {
      if (exclude.contains(key)) continue;
      futures.add(GetStorage(key).erase());
    }

    for (final key in _storageKeyRegistry) {
      if (exclude.contains(key)) continue;
      futures.add(GetStorage(key).erase());
    }

    await Future.wait(futures);
  }

  Future<void> _initAnalytics() async {
    await GetStorage.init("activity_analytics_storage");
    matrixState.client.updateAnalyticsRoomJoinRules();
    matrixState.client.addAnalyticsRoomsToSpaces();
  }

  Future<void> _onLanguageUpdate(LanguageUpdate update) async {
    // Both languages come off the update, which carries them already resolved.
    // `baseLang` is the L1 and `targetLang` the L2 (see [LanguageUpdate]) — this
    // was reporting the L1 as `target_language`, so every language change wrote
    // the learner's OWN language into the dimension that is supposed to say
    // what they are learning.
    GoogleAnalytics.setUserProperties(
      targetLanguage: update.targetLang.langCode,
      sourceLanguage: update.baseLang.langCode,
      cefrLevel: userController.profile.userSettings.cefrLevel.string,
    );

    await _clearCache(exclude: cachesKeptOnLanguageUpdate(update));
    await matrixState.client.updateBotOptions(
      userController.profile.userSettings,
    );
    await userController.updatePublicProfile();
  }

  /// The storage boxes a language change leaves alone.
  @visibleForTesting
  static List<String> cachesKeptOnLanguageUpdate(LanguageUpdate update) {
    final exclude = [
      'course_location_media_storage',
      'course_location_storage',
      'course_media_storage',
      'grammar_constructs_storage',
      // Keyed by display language and pinned version, so no language change
      // can serve a stale plan. Erasing it blanked every saved session's
      // goals until its plan was fetched again (#9683).
      'activity_plan_storage',
      // The learner's own choice of exercise types, kept until logout.
      PracticeSkillsStore.storageKey,
      // A checkout in progress, and prompts the learner has already answered
      // (the paywall, notifications, an app update): no language's content.
      'subscription_storage',
      'notifications_request_storage',
      'version_storage',
    ];

    // only clear course data if the base language has changed
    if (update.prevBaseLang == update.baseLang) {
      exclude.addAll([
        'course_storage',
        'course_topic_storage',
        'course_activity_storage',
      ]);
    }
    return exclude;
  }

  void registerStorageKey(String key) => _storageKeyRegistry.add(key);

  final Set<String> _storageKeyRegistry = {};

  static final List<String> _storageKeys = [
    'mode_list_storage',
    'activity_plan_storage',
    'bookmarked_activities',
    'objective_list_storage',
    'topic_list_storage',
    'activity_plan_search_storage',
    "version_storage",
    'lemma_storage',
    'svg_cache',
    'morphs_storage',
    'morph_meaning_storage',
    'practice_record_cache',
    'practice_selection_cache',
    'subscription_storage',
    'vocab_storage',
    'onboarding_storage',
    'analytics_request_storage',
    'activity_analytics_storage',
    'course_storage',
    'course_topic_storage',
    'course_media_storage',
    'course_location_storage',
    'course_activity_storage',
    'course_location_media_storage',
    'language_mismatch',
    'phonetic_transcription_storage',
    'phonetic_transcription_v2_storage',
    'notifications_request_storage',
    'subscription_app_ids_storage',
    'all_products_storage',
    PracticeSkillsStore.storageKey,
  ];
}
