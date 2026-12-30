import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart' as matrix;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/keyboards/keyboard_prompt_local_store.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/language_service.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/account_email_extension.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/features/user/public_profile_model.dart';
import 'package:fluffychat/features/user/server_account_data_extension.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_popup.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'user_model.dart';

class LanguageUpdate {
  final LanguageModel? prevBaseLang;
  final LanguageModel? prevTargetLang;
  final LanguageModel baseLang;
  final LanguageModel targetLang;

  LanguageUpdate({
    required this.baseLang,
    required this.targetLang,
    this.prevBaseLang,
    this.prevTargetLang,
  });
}

/// Controller that manages saving and reading of user/profile information
class UserController {
  /// A changed base or target language, kept apart from [settingsUpdateStream]
  /// because a language change also clears caches, which no other settings
  /// change needs. [PangeaController] subscribes to both and runs every side
  /// effect, so this controller stays about the data.
  final StreamController<LanguageUpdate> languageStream =
      StreamController.broadcast();
  final StreamController<Profile> settingsUpdateStream =
      StreamController.broadcast();

  /// Fires whenever the published public profile changes — every level, XP
  /// offset, analytics room id, country or bio write lands here.
  ///
  /// [PublicProfileModel] and the analytics entries inside it are mutated in
  /// place, so a surface that read [publicProfile] during build has no way to
  /// know it went stale. Reading through this stream in `build` is what keeps
  /// the level on a language row, the analytics bar and the participant list
  /// showing one number: without it a corrected level reached whichever surface
  /// happened to rebuild next and nothing else (#8582).
  /// Null means "no profile loaded" — logout clears it, and a surface still
  /// mounted must stop showing the previous account's levels rather than hold
  /// them until an unrelated rebuild (#8531).
  final StreamController<PublicProfileModel?> publicProfileStream =
      StreamController.broadcast();

  /// Cached version of the user profile, so it doesn't have
  /// to be read in from client's account data each time it is accessed.
  Profile? _cachedProfile;

  /// Whether [_cachedProfile] is the account's saved profile, or the account
  /// is known to have none. Until it is, [_cachedProfile] is a blank stand-in,
  /// and [updateProfile] refuses to save one built on it: that save replaced
  /// an account's languages with nothing (#10068).
  bool _profileRead = false;

  /// Bumped by [clear], so a read still out when the account changed is
  /// dropped instead of marking the next account's profile read.
  int _profileGeneration = 0;

  /// Saves from this device that no sync has brought back yet, oldest first.
  /// Until the newest one arrives, what a sync holds can predate it. See
  /// [_isOlderThanOwnSave].
  final List<Profile> _unsyncedSaves = [];

  /// Whether the last sync's profile was passed over for a newer save, so it
  /// is taken after all if that save fails.
  bool _skippedSync = false;

  PublicProfileModel? _publicProfile;

  /// The account [_publicProfile] was loaded for.
  ///
  /// [UserController] outlives any one login — it hangs off the process-wide
  /// [MatrixState.pangeaController] — while [client] resolves whichever account
  /// is active NOW, and the whole profile is PUT as one blob. Without the owner
  /// recorded alongside it, a blob loaded for one account is written onto the
  /// next one, giving a user a bio, country, levels and analytics room ids they
  /// never set (#8531).
  String? _publicProfileUserId;

  /// The signed-in user's public profile, or null until it has been loaded for
  /// the account that is active now. Every writer gates on that null, so it
  /// must never be left holding another account's profile.
  PublicProfileModel? get publicProfile => _publicProfile;

  /// Records the profile together with the account it belongs to. The two are
  /// only ever set as a pair, so a write cannot be aimed at the wrong account.
  void setPublicProfile(PublicProfileModel? profile, {String? userId}) {
    _publicProfile = profile;
    _publicProfileUserId = profile == null ? null : userId;
    _notifyPublicProfileChanged();
  }

  void _notifyPublicProfileChanged() {
    if (publicProfileStream.isClosed) return;
    publicProfileStream.add(_publicProfile);
  }

  /// Whether the loaded public profile belongs to the account that is active
  /// now. False while nothing is loaded, and false if the active account
  /// changed after it was loaded — both mean "do not write".
  bool get _publicProfileIsOwn =>
      _publicProfile != null && _publicProfileUserId == client.userID;

  /// Listens for account updates and updates the cached profile
  StreamSubscription? _profileListener;

  matrix.Client get client => MatrixState.pangeaController.matrixState.client;

  void _onProfileUpdate(matrix.SyncUpdate sync) {
    // Read before [_isOlderThanOwnSave] drops the saves this sync brings back.
    final fromPendingSave =
        _unsyncedSaves.isNotEmpty &&
        _unsyncedSaves.contains(
          Profile.fromAccountData(
            client.accountData[UserConstants.userProfile]?.content,
          ),
        );
    _skippedSync = _isOlderThanOwnSave(sync);
    if (!_skippedSync) _takeSyncedProfile(fromPendingSave: fromPendingSave);
  }

  /// [fromPendingSave] is whether the synced profile is one this device saved
  /// and was waiting to see come back.
  void _takeSyncedProfile({bool fromPendingSave = false}) {
    final prevTargetLang = userL2;
    final prevBaseLang = userL1;

    final profileData = client.accountData[UserConstants.userProfile]?.content;
    final Profile? fromAccountData = Profile.fromAccountData(profileData);
    if (fromAccountData != null) _profileRead = true;
    if (fromAccountData != null && fromAccountData != _cachedProfile) {
      _cachedProfile = fromAccountData;

      if ((prevTargetLang != userL2) || (prevBaseLang != userL1)) {
        if (userL1 == null || userL2 == null) {
          // if either language is null, then we want to send a settings update instead of a language update
          ErrorHandler.logError(
            e: "One of the user languages is null. Sending settings update instead of language update.",
            data: {
              'prevBaseLang': prevBaseLang?.langCode,
              'prevTargetLang': prevTargetLang?.langCode,
              'userL1': userL1?.langCode,
              'userL2': userL2?.langCode,
              // CLIENT-BDS: whether the synced code was missing, empty, or a
              // code the language list does not know, and whether this
              // device wrote it. Codes only, never learner text.
              ...syncedLanguageEvidence(
                profileData,
                fromPendingSave: fromPendingSave,
              ),
            },
          );
          settingsUpdateStream.add(fromAccountData);
          return;
        }
        languageStream.add(
          LanguageUpdate(
            baseLang: userL1!,
            targetLang: userL2!,
            prevBaseLang: prevBaseLang,
            prevTargetLang: prevTargetLang,
          ),
        );
      } else {
        settingsUpdateStream.add(fromAccountData);
      }
    }
  }

  /// Report data for a synced profile that left a language unresolved: each
  /// raw code as synced (`absent`, `empty`, or the code itself), whether the
  /// language list resolves it, and whether this device wrote the profile.
  @visibleForTesting
  static Map<String, Object?> syncedLanguageEvidence(
    Map<String, dynamic>? profileData, {
    required bool fromPendingSave,
  }) {
    final settings = profileData?[UserConstants.userSettings];
    Object? raw(String key) => settings is Map ? settings[key] : null;
    String describe(Object? code) => switch (code) {
      null => 'absent',
      final String c when c.isEmpty => 'empty',
      final String c => c,
      _ => 'not_a_string',
    };
    bool resolves(Object? code) {
      if (code is! String || code.isEmpty) return false;
      final lang = PLanguageStore.byLangCode(code);
      return lang != null && lang.langCode != LanguageKeys.unknownLanguage;
    }

    final target = raw(ModelKey.targetLanguage);
    final source = raw(ModelKey.sourceLanguage);
    return {
      'hasUserSettings': settings is Map,
      'syncedTargetCode': describe(target),
      'syncedSourceCode': describe(source),
      'syncedTargetResolves': resolves(target),
      'syncedSourceResolves': resolves(source),
      'fromPendingSave': fromPendingSave,
    };
  }

  /// Whether the synced profile is from before this device's newest save.
  /// Taking it would undo that save until its own sync arrived: a tutorial the
  /// learner had just skipped came straight back (#9872). A profile this
  /// device never saved is another device's change, and is always taken.
  bool _isOlderThanOwnSave(matrix.SyncUpdate sync) {
    if (_unsyncedSaves.isEmpty) return false;

    final bringsProfile =
        sync.accountData?.any((e) => e.type == UserConstants.userProfile) ??
        false;
    if (!bringsProfile) return true;

    final synced = Profile.fromAccountData(
      client.accountData[UserConstants.userProfile]?.content,
    );
    final index = synced == null ? -1 : _unsyncedSaves.lastIndexOf(synced);
    if (index == -1) {
      _unsyncedSaves.clear();
      return false;
    }
    _unsyncedSaves.removeRange(0, index + 1);
    return _unsyncedSaves.isNotEmpty;
  }

  /// The user's profile. Will be empty if the client's accountData hasn't
  /// been loaded yet (if the first sync hasn't gone through yet)
  /// or if the user hasn't yer set their date of birth.
  Profile get profile {
    /// if the profile is cached, return it
    if (_cachedProfile != null) return _cachedProfile!;

    /// if account data is empty, return an empty profile
    if (client.accountData.isEmpty) {
      return Profile.emptyProfile;
    }

    /// try to get the account data in the up-to-date format
    final Profile? fromAccountData = Profile.fromAccountData(
      client.accountData[UserConstants.userProfile]?.content,
    );

    if (fromAccountData != null) {
      _cachedProfile = fromAccountData;
      return fromAccountData;
    }

    // Not cached or saved: the copy on this device can lack a profile the
    // account has, so whether there is one to migrate is only known once
    // [_readSavedProfile] has asked the server.
    return Profile.migrateFromAccountData() ?? Profile.emptyProfile;
  }

  /// Loads the account's saved profile into [_cachedProfile], asking the
  /// server when this device's copy has none (#10068). An account the server
  /// has none for gets its legacy settings migrated, or a blank profile.
  /// Throws, leaving the profile unread, when the server cannot be read: the
  /// original error, so ErrorHandler and the caller's error copy still see an
  /// offline device, an expired token or a logout for what it is.
  Future<void> _readSavedProfile() async {
    final generation = _profileGeneration;
    await client.readMissingAccountData(UserConstants.userProfile);
    // Read since, by a sync, or by now about another account.
    if (_profileRead || generation != _profileGeneration) return;

    final saved = Profile.fromAccountData(
      client.accountData[UserConstants.userProfile]?.content,
    );
    if (saved != null) {
      _cachedProfile = saved;
      _profileRead = true;
      return;
    }

    final migrated = Profile.migrateFromAccountData();
    _cachedProfile = migrated ?? Profile.emptyProfile;
    _profileRead = true;
    if (migrated != null) await migrated.saveProfileData();
  }

  /// Updates the user's profile with the given [update] function and saves it.
  ///
  /// Every path that changes settings writes through here, the language chip
  /// and switcher included, however far they sit from the settings page. The
  /// write comes back in a sync, which fires [languageStream] or
  /// [settingsUpdateStream], and those streams are the one trigger for
  /// updating the bot and the public profile; only the bot settings dialog
  /// also updates the bot directly (profile.instructions.md, "Where settings
  /// are changed", 5).
  Future<void> updateProfile(
    Profile Function(Profile) update, {
    waitForDataInSync = false,
  }) async {
    await initialize();
    // initialize() could not read it; the server may answer now. If not, the
    // save is refused with the read's error, which the caller reports as it
    // does a failed save.
    if (!_profileRead) await _readSavedProfile();
    if (!_profileRead) {
      // The account changed while the profile was being read.
      throw StateError('Profile save refused: the account changed');
    }
    final prevHash = profile.hashCode;
    // Every path that changes the target language funnels through here, so
    // this is the single place the autocorrect reset needs to be enforced.
    final updatedProfile = Profile.resetAutocorrectIfLanguageChanged(
      profile,
      update(profile),
    );

    if (updatedProfile.hashCode == prevHash) {
      // no changes were made, so don't save
      return;
    }

    // A copy as a sync will bring it back: callers edit the profile in place.
    final save = Profile.fromAccountData(
      jsonDecode(jsonEncode(updatedProfile.toJson())),
    )!;
    _unsyncedSaves.add(save);
    try {
      await updatedProfile.saveProfileData(
        waitForDataInSync: waitForDataInSync,
      );
    } catch (_) {
      _unsyncedSaves.removeWhere((pending) => identical(pending, save));
      if (_unsyncedSaves.isEmpty && _skippedSync) {
        _skippedSync = false;
        _takeSyncedProfile();
      }
      rethrow;
    }
  }

  /// True when [language] is the learner's base language, short-code
  /// compared (so 'es' matches a base of 'es-MX') — the rule
  /// [IdenticalLanguageException] enforces inside the profile write
  /// (language-switching.instructions.md, "A switch to the learner's base
  /// language is refused before it starts"). Callers that offer a switch before it's
  /// attempted — the language switcher sheet's row list — use this to know
  /// up front, rather than reacting to the throw.
  static bool isBaseLanguage(LanguageModel language, String? baseLangCode) {
    final baseLangShort = baseLangCode?.split('-').first;
    return baseLangShort != null && language.langCodeShort == baseLangShort;
  }

  /// True when [language] is already the learner's target language,
  /// short-code compared the same way [isBaseLanguage] is.
  static bool isCurrentTargetLanguage(
    LanguageModel language,
    String? targetLangCode,
  ) {
    final targetLangShort = targetLangCode?.split('-').first;
    return targetLangShort != null && language.langCodeShort == targetLangShort;
  }

  /// Whether a content language chip should tint itself and offer a switch
  /// to [language] (language-switching.instructions.md,
  /// point 1): not when it's already the learner's target, and not when
  /// it's their base language — a switch there is refused, so there's
  /// nothing to offer.
  static bool canSwitchTo(
    LanguageModel language, {
    required String? targetLangCode,
    required String? baseLangCode,
  }) =>
      !isCurrentTargetLanguage(language, targetLangCode) &&
      !isBaseLanguage(language, baseLangCode);

  /// Switches the learner's target language — the one write every inline
  /// switch path shares (language-switching.instructions.md):
  /// the send-time mismatch popup, the reading-toolbar snackbar, and the
  /// language switcher sheet. Throws [IdenticalLanguageException] rather
  /// than writing when [language] is the learner's base language.
  Future<void> updateTargetLanguage(LanguageModel language) async {
    await updateProfile((profile) {
      if (isBaseLanguage(language, profile.userSettings.sourceLanguage)) {
        throw IdenticalLanguageException();
      }

      return profile.copyWith(
        userSettings: profile.userSettings.copyWith(
          targetLanguage: language.langCode,
        ),
      );
    }, waitForDataInSync: true);
  }

  /// A completer for the profile model of a user.
  Completer<void> initCompleter = Completer<void>();
  bool _initializing = false;

  /// Initializes the user's profile. Runs a function to wait for account data to load,
  /// read account data into profile, and migrate any missing info from the pangea profile.
  /// Finally, it adds a listen to update the profile data when new account data comes in.
  Future<void> initialize() async {
    if (_initializing || initCompleter.isCompleted) {
      return initCompleter.future;
    }

    _initializing = true;

    try {
      await _initialize();

      _profileListener ??= client.onSync.stream
          .where((sync) => sync.accountData != null)
          .listen(_onProfileUpdate);

      addAnalyticsRoomIdsToPublicProfile();

      if (profile.userSettings.targetLanguage != null &&
          profile.userSettings.targetLanguage!.isNotEmpty &&
          userL2 == null) {
        // update the language list and send an update to refresh analytics summary
        await PLanguageStore.initialize(forceRefresh: true);
      }
    } catch (err, s) {
      ErrorHandler.logError(e: err, s: s, data: {});
    } finally {
      if (!initCompleter.isCompleted) {
        initCompleter.complete();
      }
      _initializing = false;
    }

    return initCompleter.future;
  }

  /// Initializes the user's profile by waiting for account data to load, reading in account
  /// data to profile, and migrating from the pangea profile if the account data is not present.
  Future<void> _initialize() async {
    // Profile.effectiveAutocorrect reads the observed-keyboard store
    // synchronously (it is consumed from build methods), so the store has to
    // be in memory before any real profile exists — otherwise autocorrect
    // resolves off on iOS for whatever window the load takes.
    await ObservedKeyboardStore.ready;

    // wait for account data to load
    // as long as it's not null, then this we've already migrated the profile
    if (client.prevBatch == null) {
      await client.onSync.stream.first;
    }

    // Pinned before the awaits below: the account can change while the profile
    // request is in flight, and what is loaded here must be attributed to the
    // account it was actually read for, never to whoever is active when it
    // lands.
    final userId = client.userID;
    if (userId == null) return;
    try {
      await _readSavedProfile();
    } catch (e, s) {
      // Not fatal: the app opens on a blank stand-in, and every save waits
      // until the profile can be read (see updateProfile).
      _cachedProfile ??= Profile.emptyProfile;
      ErrorHandler.logError(e: e, s: s, data: {});
    }

    try {
      final resp = await client.getUserProfile(userId);
      setPublicProfile(
        PublicProfileModel.fromJson(resp.additionalProperties),
        userId: userId,
      );
    } catch (e) {
      // getting a 404 error for some users without pre-existing profile
      // still want to set other properties, so catch this error
      setPublicProfile(
        PublicProfileModel(analytics: AnalyticsProfileModel()),
        userId: userId,
      );
    }

    // Not awaited: publishes are serialized, so waiting here would hold up
    // startup, analytics included, behind a slow profile write. Its errors are
    // logged inside the publish chain.
    unawaited(updatePublicProfile());

    // Do not await. This function pulls level from analytics,
    // so it waits for analytics to finish initializing. Analytics waits for user controller to
    // finish initializing, so this would cause a deadlock.
    final l2 = userL2;
    if (publicProfile!.analytics.isEmpty && l2 != null) {
      final analyticsService =
          MatrixState.pangeaController.matrixState.analyticsDataService;

      final data = await analyticsService.derivedData(l2.langCodeShort);
      updateAnalyticsProfile(languageCode: l2.langCodeShort, level: data.level);
    }
  }

  void clear() {
    _initializing = false;
    initCompleter = Completer<void>();
    _cachedProfile = null;
    _profileRead = false;
    _profileGeneration++;
    _unsyncedSaves.clear();
    _skippedSync = false;
    setPublicProfile(null);
    _profileListener?.cancel();
    _profileListener = null;
    // The publish queue is deliberately NOT reset here. Reassigning the chain
    // cannot detach a callback already registered on the old future — Dart
    // futures do not cancel — so it would not drop the queued save it looks
    // like it drops, and starting a fresh chain while a request is still in
    // flight lets the next publish overlap it: the last-write-wins loss the
    // chain exists to prevent. A save that outlives the logout is instead
    // refused, quietly, by the ownership check in [_publishProfile].
  }

  /// Reinitializes the user's profile
  /// This method should be called whenever the user's login status changes
  Future<void> reinitialize() async {
    clear();
    await initialize();
  }

  /// Retrieves matrix access token.
  String get accessToken {
    final token = client.accessToken;
    if (token == null) throw const NotLoggedInException();
    return token;
  }

  /// Whether the account is past onboarding: its L2 is saved and no onboarding
  /// run is left unfinished (onboarding.instructions.md § What onboarding
  /// reads and saves).
  Future<bool> get finishedOnboarding async {
    try {
      // the function fetchUserModel() uses a completer, so it shouldn't
      // re-call the endpoint if it has already been called
      await initialize();
      // Without the saved profile its L2 is unknown, and deciding from the
      // blank stand-in sends an account with one to onboarding (#10068).
      if (!_profileRead) await _readSavedProfile();
      try {
        await client.readMissingAccountData(
          PangeaEventTypes.onboardingProgress,
        );
      } catch (e, s) {
        // Decided from this device's marks instead, as before #10068: an
        // unread run is let into the app with its L2 rather than sent back
        // to onboarding.
        ErrorHandler.logError(e: e, s: s, data: {});
      }
      return profile.userSettings.targetLanguage != null &&
          !client.onboardingUnfinished;
    } catch (err, s) {
      ErrorHandler.logError(e: err, s: s, data: {});
      return false;
    }
  }

  /// Returns a boolean value indicating whether the user is currently in the trial window.
  bool inTrialWindow({int trialDays = 7}) {
    final DateTime? createdAt = profile.userSettings.createdAt;
    if (createdAt == null) {
      return false;
    }

    return createdAt.isAfter(
      DateTime.now().subtract(Duration(days: trialDays)),
    );
  }

  /// The signed-in account's email address, read from the homeserver, or
  /// null when it has none.
  Future<String?> get userEmail => client.accountEmail;

  /// Serializes the profile publishes, which all write the one field with
  /// whatever the profile holds at that moment.
  ///
  /// [_saveChain] is the tail of the running sequence; [_saveQueued] is true
  /// while a save that has not yet serialized its payload is waiting on it.
  Future<void> _saveChain = Future.value();
  bool _saveQueued = false;

  /// Publishes the current public profile, one write at a time.
  ///
  /// Coalesced rather than queued: every caller writes the SAME field with
  /// whatever the profile holds now, so a save that is already waiting will
  /// carry this caller's change too and running both would just repeat the
  /// request. Overlapping them is the actual hazard — the whole profile goes up
  /// as one blob and concurrent PUTs are last-write-wins on the wire, so an
  /// older blob could land after a newer one and silently undo it. Four call
  /// sites publish here, several without awaiting.
  ///
  /// The payload is built inside the chain, not by the caller, so a save that
  /// waited its turn sends the state as of its turn rather than a snapshot
  /// taken before the write it was queued behind.
  Future<void> _savePublicProfileUpdate() {
    // Announced HERE, before the queue wait — callers mutate the in-memory
    // profile and then call this, and that mutated object is what every surface
    // renders. Announcing from inside the publish would hold the update back
    // for however long the chain ahead of it takes, which is the staleness the
    // stream exists to remove (#8582).
    _notifyPublicProfileChanged();

    if (_saveQueued) return _saveChain;

    _saveQueued = true;
    _saveChain = _saveChain.then((_) async {
      // Cleared before the payload is built: from here a new caller's change
      // is not covered by this save and needs one of its own.
      _saveQueued = false;
      try {
        await _publishProfile();
      } catch (e, s) {
        // Nothing may leave this chain in a failed state. A failed future
        // short-circuits every `.then` registered after it, so a single throw
        // would silently stop the profile publishing again for the rest of the
        // session and strand _saveQueued — and most callers do not await, so it
        // would surface only as an unhandled async error.
        ErrorHandler.logError(e: e, s: s, data: {});
      }
    });
    return _saveChain;
  }

  Future<void> _publishProfile() async {
    // Last line of defence, past every caller's own guard: the profile in hand
    // is written only to the account it was loaded for. Reported once a session
    // because a refusal repeats for as long as the mismatch lasts.
    if (_publicProfile == null) {
      // Nothing loaded: the profile was cleared while this publish sat in the
      // queue, which is ordinary logout timing rather than a fault. Reporting
      // it would drown the signal below, which is meant to be rare.
      return;
    }

    if (!_publicProfileIsOwn) {
      await ErrorHandler.logErrorOnce(
        key: 'public-profile-write-refused',
        e: "Refused to write a public profile that belongs to another account",
        s: StackTrace.current,
        data: {'loadedFor': _publicProfileUserId, 'activeUser': client.userID},
        level: SentryLevel.warning,
      );
      return;
    }

    final content = publicProfile!.toJson();
    try {
      // Bounded, because every later publish queues behind this one: the Matrix
      // profile PUT has no timeout of its own, so a request that stalls rather
      // than fails would wedge the chain for the rest of the session.
      // Abandoning a stalled write does not recall it, so in that one case it
      // can still land after a later one; the alternative was a queue that
      // stops forever. Nothing retries, so the published profile can sit
      // behind what the app holds until the next change or the next startup.
      await client
          .setUserProfile(
            client.userID!,
            PangeaEventTypes.profileAnalytics,
            content,
          )
          .timeoutNamed(
            const Duration(seconds: 30),
            'setUserProfile: profile analytics',
          );
    } catch (e, s) {
      // Swallowed, so one failed publish cannot break the chain every later
      // publish is queued behind.
      ErrorHandler.logError(e: e, s: s, data: {'content': content});
    }
  }

  /// Publishes [level] as the learner's level in [languageCode]'s language.
  ///
  /// [languageCode] is required, and callers pass the language the level was
  /// actually computed from. It used to default to whatever `userL2` held when
  /// the call ran, which is not the same thing: a level is computed from one
  /// language's analytics across several awaits, and a switch landing in that
  /// window filed the old language's level under the new language's key —
  /// French's level 4 published as the learner's Dutch level (#8582).
  Future<void> updateAnalyticsProfile({
    required String languageCode,
    required int level,
  }) async {
    if (!_publicProfileIsOwn) return;

    final analytics = publicProfile!.analytics;
    final language = _shortCode(languageCode);
    final analyticsRoomId = _ownAnalyticsRoomIdFor(language);

    // target/base mirror the learner's current setting, which is independent
    // of the language this level belongs to.
    final targetLanguage = userL2?.langCodeShort;
    final baseLanguage = userL1?.langCodeShort;

    if (analytics.targetLanguage == targetLanguage &&
        analytics.baseLanguage == baseLanguage &&
        analytics.languageAnalytics?[language]?.level == level &&
        analytics.analyticsRoomIdByLanguage(language) == analyticsRoomId) {
      return;
    }

    if (targetLanguage != null) analytics.targetLanguage = targetLanguage;
    if (baseLanguage != null) analytics.baseLanguage = baseLanguage;
    analytics.setLanguageInfo(language, level, analyticsRoomId);

    await _savePublicProfileUpdate();
  }

  /// Publishes [stars] as the learner's banked star total in [languageCode],
  /// raising the published number and never lowering it.
  ///
  /// Only the language being studied is published, as with the level: it is the
  /// one other people read and the one this device is best placed to count.
  /// See public-profile.instructions.md.
  Future<void> updateAnalyticsStars({
    required String languageCode,
    required int stars,
  }) async {
    if (!_publicProfileIsOwn) return;

    if (!publicProfile!.analytics.raiseStars(languageCode, stars)) return;
    await _savePublicProfileUpdate();
  }

  /// Publishes [canDoStars] as the learner's Can-Do stars in [languageCode],
  /// raising the published number and never lowering it.
  Future<void> updateCanDoStars({
    required String languageCode,
    required int canDoStars,
  }) async {
    if (!_publicProfileIsOwn) return;

    if (!publicProfile!.analytics.raiseCanDoStars(languageCode, canDoStars)) {
      return;
    }
    await _savePublicProfileUpdate();
  }

  static String _shortCode(String langCode) => langCode.split('-').first;

  /// The id of this user's own analytics room for [language] (a short code).
  ///
  /// Goes through [ownAnalyticsRoomLocal] rather than scanning
  /// [allMyAnalyticsRooms] directly, because a learner can end up with more
  /// than one analytics room for a language and that lookup resolves the
  /// CANONICAL one (the oldest). Analytics itself reads and writes the
  /// canonical room, and the teacher dashboard (and the instructor-access
  /// grant, before that room has synced) reads whatever id is published
  /// here — so picking a different room publishes an id the rest of the
  /// system ignores, and one that can change between calls as room ordering
  /// shifts.
  String? _ownAnalyticsRoomIdFor(String language) {
    final model = PLanguageStore.byLangCode(language);
    if (model == null) return null;
    return client.ownAnalyticsRoomLocal(lang: model)?.id;
  }

  /// Publishes the id of each of this user's analytics rooms beside its
  /// language's entry, and drops ids naming rooms this user did not create.
  /// Runs at startup and whenever an analytics room is created.
  Future<void> addAnalyticsRoomIdsToPublicProfile() async {
    if (!_publicProfileIsOwn ||
        publicProfile?.analytics.languageAnalytics == null) {
      return;
    }
    final analyticsRooms = client.allMyAnalyticsRooms;

    // Drop any analytics room id naming a room this user did not create. Such
    // an id arrived with another account's blob (#8531) and is not decoration:
    // the instructor-access grant reads it to choose the room it invites
    // instructors into, and Synapse rejects a room the caller did not create —
    // so a foreign id silently leaves this student's instructors with no
    // analytics access at all. The room id is the only field here whose owner
    // is verifiable, so it is the only one repaired; a level that came from the
    // same blob is left to the normal analytics update, which overwrites it for
    // the language the user actually studies.
    //
    // An account with no analytics room is repaired too: nothing else ever
    // drops its copied id, and its join-time grant sent it (CLIENT-EFF). Safe
    // against a room that has not surfaced in sync yet, one made on another
    // device since this one last synced: an id cleared in error is restored by
    // the loop below on the next init.
    final droppedForeignIds = publicProfile!.analytics
        .clearForeignAnalyticsRoomIds(
          analyticsRooms.map((room) => room.id).toSet(),
        );
    // With no room to add, only a repair is worth publishing; anything else
    // would re-send an unchanged profile on every startup.
    if (analyticsRooms.isEmpty && !droppedForeignIds) return;

    for (final analyticsRoom in analyticsRooms) {
      final madeForLang = analyticsRoom.madeForLang;
      if (madeForLang == null) continue;

      final language = _shortCode(madeForLang);
      final entry = publicProfile!.analytics.languageAnalytics?[language];
      if (entry == null || entry.analyticsRoomId == analyticsRoom.id) continue;

      publicProfile!.analytics.setLanguageInfo(
        language,
        entry.level,
        analyticsRoom.id,
      );
    }

    await _savePublicProfileUpdate();
  }

  /// Adds [offset] to the XP offset published for [languageCode]'s language.
  /// The language is required for the same reason it is on
  /// [updateAnalyticsProfile]: the offset is derived from one language's XP.
  Future<void> addXPOffset(int offset, String languageCode) async {
    if (!_publicProfileIsOwn) return;

    final language = _shortCode(languageCode);
    publicProfile!.analytics.addXPOffset(
      language,
      offset,
      _ownAnalyticsRoomIdFor(language),
    );
    await _savePublicProfileUpdate();
  }

  /// Copies country and bio from [UserSettings] to the public profile.
  ///
  /// They are kept in the private settings and copied here, rather than
  /// living only in the public profile, so the settings page saves everything
  /// through one path (public-profile.instructions.md, "How it stays
  /// in sync").
  Future<void> updatePublicProfile() async {
    final current = publicProfile;
    if (current == null || !_publicProfileIsOwn) return;
    if (current.country == profile.userSettings.country &&
        current.about == profile.userSettings.about) {
      return;
    }

    // Built rather than copied: the mirror has to be able to CLEAR. country and
    // about are whatever UserSettings holds, null included — toJson omits a
    // null field and the PUT replaces the whole profile object, so the key is
    // removed server-side. A sync that can only overwrite and never clear
    // cannot converge: it re-writes the stale value on every settings update,
    // which is why a foreign bio survived every later edit (#8531).
    setPublicProfile(
      PublicProfileModel(
        analytics: current.analytics,
        country: profile.userSettings.country,
        about: profile.userSettings.about,
      ),
      userId: _publicProfileUserId,
    );

    await _savePublicProfileUpdate();
  }

  Future<AnalyticsProfileModel> getPublicAnalyticsProfile(String userId) async {
    try {
      if (userId == BotName.byEnvironment) {
        return AnalyticsProfileModel();
      }

      final resp = await client.getUserProfile(userId);
      return AnalyticsProfileModel.fromJson(resp.additionalProperties);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {userId: userId});
      return AnalyticsProfileModel();
    }
  }

  Future<PublicProfileModel?> getPublicProfile(String userId) async {
    try {
      if (userId == BotName.byEnvironment) {
        return PublicProfileModel(analytics: AnalyticsProfileModel());
      }

      final resp = await client.getUserProfile(userId);
      return PublicProfileModel.fromJson(resp.additionalProperties);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {userId: userId});
      return null;
    }
  }

  bool isToolEnabled(ToolSetting setting) {
    return userToolSetting(setting);
  }

  /// Sets Listen First from the writing assistance card.
  ///
  /// The learning settings page writes the same field through its own pending
  /// -profile flow; both surfaces read it back as
  /// `ToolSetting.listenFirst.enabled`, so the card and the settings row can
  /// never disagree.
  Future<void> setListenFirst(bool value) => updateProfile(
    (profile) => profile.copyWith(
      toolSettings: profile.toolSettings.copyWith(listenFirst: value),
    ),
  );

  bool userToolSetting(ToolSetting setting) {
    switch (setting) {
      case ToolSetting.autoIGC:
        return profile.toolSettings.autoIGC;
      case ToolSetting.enableAutocorrect:
        return profile.effectiveAutocorrect;
      case ToolSetting.audioWords:
        return profile.toolSettings.audioWords;
      case ToolSetting.audioChoices:
        return profile.toolSettings.audioChoices;
      case ToolSetting.listenFirst:
        return profile.toolSettings.listenFirst;
      case ToolSetting.hearItFirst:
        return profile.toolSettings.hearItFirst;
      case ToolSetting.audioOnNewMessage:
        return profile.toolSettings.audioOnNewMessage;
      case ToolSetting.audioOnMessageClick:
        return profile.toolSettings.audioOnMessageClick;
    }
  }

  String? get userL1Code {
    final source = profile.userSettings.sourceLanguage;
    return source == null || source.isEmpty
        ? LanguageService.systemLanguage?.langCode
        : source;
  }

  String? get userL2Code {
    final target = profile.userSettings.targetLanguage;
    return target == null || target.isEmpty ? null : target;
  }

  /// The base/target language codes for [client]'s OWN account, read straight
  /// from that client's account data.
  ///
  /// [userL1Code]/[userL2Code] above go through [profile], which is cached on
  /// THIS controller and reads [client] — the getter resolving whichever
  /// account is FOREGROUNDED. That is what a settings screen wants. It is not
  /// what a call wants: a call binds its call service and its analytics sink to
  /// the ROOM's account, and stamps the room's account onto the transcript half
  /// it publishes, so reading the languages through the foregrounded account
  /// lets a learner signed into two accounts have a call transcribed against
  /// the wrong pair — and the target language decides the whole provider chain
  /// server-side, so wrong means EMPTY, not merely approximate
  /// (pangeachat/.github#410).
  ///
  /// Takes the client explicitly and never reads or writes [_cachedProfile], so
  /// it can neither answer with, nor corrupt the cache for, any account but the
  /// one it was asked about. Deliberately READ-ONLY: [profile]'s legacy path
  /// also SAVES the migrated blob, and that write lands on the foregrounded
  /// account — a call must not write to any account, least of all one it does
  /// not own. The legacy FORMAT is still read; only the write is dropped, and
  /// the migration still happens the next time a profile surface reads it.
  ///
  /// L1 keeps [userL1Code]'s device-level fallback to the system language, so a
  /// single-account learner sees exactly what they saw before. L2 has none: an
  /// unset target language answers null, never something borrowed.
  static ({String? l1, String? l2}) languageCodesFor(matrix.Client client) {
    final settings =
        Profile.fromAccountData(
          client.accountData[UserConstants.userProfile]?.content,
        )?.userSettings ??
        UserSettings.migrateFromAccountData(client: client) ??
        UserSettings();

    final source = settings.sourceLanguage;
    final target = settings.targetLanguage;
    return (
      l1: source == null || source.isEmpty
          ? LanguageService.systemLanguage?.langCode
          : source,
      l2: target == null || target.isEmpty ? null : target,
    );
  }

  /// The language content should display in: the target language (L2) when
  /// the "app in target language" toggle is on, else the native language (L1).
  /// Mirrors the app-copy locale resolution in `MatrixState.setAppLanguage`,
  /// including its fallback to L1 when no target is set.
  String? get displayLanguageCode => profile.userSettings.appLanguageIsTarget
      ? (userL2Code ?? userL1Code)
      : userL1Code;

  LanguageModel? get userL1 {
    if (userL1Code == null) return null;
    final langModel = PLanguageStore.byLangCode(userL1Code!);
    return langModel?.langCode == LanguageKeys.unknownLanguage
        ? null
        : langModel;
  }

  LanguageModel? get userL2 {
    if (userL2Code == null) return null;
    final langModel = PLanguageStore.byLangCode(userL2Code!);
    return langModel?.langCode == LanguageKeys.unknownLanguage
        ? null
        : langModel;
  }

  LanguageLevelTypeEnum? get userCefrLevel => profile.userSettings.cefrLevel;

  DateTime? get createdAt => profile.userSettings.createdAt;

  bool get showDeveloperOptions => profile.toolSettings.showDeveloperOptions;

  bool get languagesSet =>
      userL1Code != null &&
      userL2Code != null &&
      userL1Code!.isNotEmpty &&
      userL2Code!.isNotEmpty &&
      userL1Code != LanguageKeys.unknownLanguage &&
      userL2Code != LanguageKeys.unknownLanguage;
}
