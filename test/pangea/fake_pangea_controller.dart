import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart' show Client;

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/features/user/public_profile_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The smallest controller that satisfies
/// `MatrixState.isPangeaControllerInitialized` and serves a viewer L1.
///
/// Repos gate their reads on that getter (#8339), so a test that wants the repo
/// to actually reach the network path must install one of these. By default it
/// has no access token, so the fetch still fails inside `BaseRepo._fetch`'s
/// try/catch and surfaces as `Result.error` — the shape most repo tests want.
/// Pass [accessToken] to get past that and drive the real request path (against
/// a `MockClient`), which is what a test of the failure *contract* needs.
class FakePangeaController implements PangeaController {
  @override
  final UserController userController;

  @override
  final SubscriptionController subscriptionController;

  /// [analyticsProfiles] serves a public analytics profile per user id; anyone
  /// absent gets an empty profile.
  /// [subscribed] answers `subscriptionController.showSubscriptionGatedContent`
  /// -- true by default, matching what the REAL controller answers before its
  /// own state resolves (`SubscriptionLoading`), so a test that never mentions
  /// subscriptions keeps seeing gated content exactly as it did before this
  /// field existed (#8792). [client] is what `matrixState.client` and
  /// `userController.client` answer, for a widget that reads the signed-in
  /// client through here — the course plan does, via `TutorialSeenBackfill`.
  /// [userL2] is the learner's target language and [userL1] their base
  /// language as a model; none by default.
  /// [analytics] replaces the analytics of a learner who has used no words.
  /// [finishedOnboarding] answers `userController.finishedOnboarding`, for a
  /// test that follows a sign-in to where the app decides the landing page.
  FakePangeaController({
    String? userL1Code = 'en',
    LanguageModel? userL1,
    LanguageModel? userL2,
    String? accessToken,
    Map<String, AnalyticsProfileModel> analyticsProfiles = const {},
    bool subscribed = true,
    Client? client,
    AnalyticsDataService? analytics,
    Future<bool> Function()? finishedOnboarding,
  }) : userController = _FakeUserController(
         userL1Code,
         userL1,
         userL2,
         accessToken,
         analyticsProfiles,
         finishedOnboarding,
         client,
       ),
       subscriptionController = _FakeSubscriptionController(subscribed),
       matrixState = _FakeMatrixState(client, analytics);

  /// The one slice of [MatrixState] a widget test reaches through this
  /// controller: `MissionXpCache.ensureWired` subscribes to
  /// `matrixState.analyticsServiceIfExists.updateDispatcher.constructUpdateStream`
  /// from every `QuestObjectivesLoader` constructor (#9420), so any widget
  /// that mounts a loader — the course context bar, the course card — threw
  /// `Null is not a subtype of MatrixState` from [noSuchMethod] before it
  /// could build. Nothing emits on the stream unless a test does.
  @override
  final MatrixState matrixState;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeMatrixState implements MatrixState {
  _FakeMatrixState(this._client, AnalyticsDataService? analytics)
    : analyticsDataService = analytics ?? _FakeAnalyticsDataService();

  final Client? _client;

  // Without a client this answers as it did before the field existed: null,
  // through [noSuchMethod].
  @override
  Client get client => _client ?? noSuchMethod(Invocation.getter(#client));

  @override
  final AnalyticsDataService analyticsDataService;

  @override
  AnalyticsDataService? get analyticsServiceIfExists => analyticsDataService;

  // `State` is `Diagnosticable`, whose `toString` takes a level; an
  // implementer has to match that signature or the analyzer rejects it.
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeAnalyticsDataService implements AnalyticsDataService {
  @override
  final AnalyticsUpdateDispatcher updateDispatcher =
      _FakeAnalyticsUpdateDispatcher();

  /// A learner who has used no words yet.
  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    List<ConstructIdentifier> ids,
    String language,
  ) async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeAnalyticsUpdateDispatcher implements AnalyticsUpdateDispatcher {
  @override
  final StreamController<AnalyticsStreamUpdate> constructUpdateStream =
      StreamController<AnalyticsStreamUpdate>.broadcast();

  @override
  final StreamController<ConstructLevelUpdate> constructLevelUpdateStream =
      StreamController<ConstructLevelUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A [SubscriptionController] whose gate is a plain fixed answer rather than
/// the real controller's RevenueCat-backed state machine.
///
/// #8792's paywall needs a viewer that is subscribed or is not, without
/// driving the real controller's private `_state`/`_inTrialWindow` machinery
/// -- the latter reaches back into `MatrixState.pangeaController
/// .userController.inTrialWindow()`, which is one more seam a test of an
/// unrelated feature should not have to wire. A test that wants a viewer to
/// DOWNGRADE mid-test installs a SECOND `FakePangeaController` over
/// `MatrixState.pangeaController` rather than mutating this one in place --
/// see the paywall's own "checked at read time" root principle, which is what
/// makes swapping the whole controller equivalent to flipping this field
/// would have been.
class _FakeSubscriptionController implements SubscriptionController {
  _FakeSubscriptionController(this.showSubscriptionGatedContent);

  @override
  final bool showSubscriptionGatedContent;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeUserController implements UserController {
  _FakeUserController(
    this._userL1Code,
    this._userL1,
    this._userL2,
    this._accessToken,
    this._analyticsProfiles,
    this._finishedOnboarding,
    this._client,
  );

  final String? _userL1Code;
  final LanguageModel? _userL1;
  final LanguageModel? _userL2;
  final String? _accessToken;
  final Map<String, AnalyticsProfileModel> _analyticsProfiles;
  final Future<bool> Function()? _finishedOnboarding;
  final Client? _client;

  // Without one these fall through to [noSuchMethod], as before the fields
  // existed.
  @override
  Client get client => _client ?? noSuchMethod(Invocation.getter(#client));

  @override
  String? get userL1Code => _userL1Code;

  @override
  Future<bool> get finishedOnboarding =>
      _finishedOnboarding?.call() ??
      noSuchMethod(Invocation.getter(#finishedOnboarding));

  @override
  LanguageModel? get userL1 => _userL1;

  @override
  LanguageModel? get userL2 => _userL2;

  /// Mirrors the real controller, which throws rather than serving a null token
  /// when nobody is logged in.
  @override
  String get accessToken =>
      _accessToken ?? (throw const NotLoggedInException());

  /// Left uncompleted, which is what the real controller looks like before the
  /// profile lands. Callers that read it — `InstructionsEnum.isToggledOff`, for
  /// one — take their "profile not ready" branch, rather than the
  /// `Null is not a subtype of Completer` they'd get from [noSuchMethod].
  @override
  Completer<void> initCompleter = Completer<void>();

  /// Tool toggles read as off. Callers that read a toggle would otherwise get
  /// the `noSuchMethod` null and throw `Null is not a subtype of bool`.
  @override
  bool isToolEnabled(ToolSetting setting) => false;

  /// No profile unless the test gave the user one, delivered as a real future —
  /// `LevelDisplayName._fetchProfile` awaits this in initState, where the
  /// `noSuchMethod` null would throw
  /// `Null is not a subtype of Future<PublicProfileModel?>`.
  @override
  Future<PublicProfileModel?> getPublicProfile(String userId) async {
    final analytics = _analyticsProfiles[userId];
    return analytics == null ? null : PublicProfileModel(analytics: analytics);
  }

  /// The real controller answers an empty profile for a user with none, so
  /// this must never be null.
  @override
  Future<AnalyticsProfileModel> getPublicAnalyticsProfile(
    String userId,
  ) async => _analyticsProfiles[userId] ?? AnalyticsProfileModel();

  /// Languages unset — the fresh-profile default. The chat-list preview reads
  /// this (`_LastEventPreview._showPangeaContent`), where the [noSuchMethod]
  /// null would throw `Null is not a subtype of bool`.
  @override
  bool get languagesSet => false;

  /// A real, never-firing stream. Every content-language chip subscribes to
  /// this in build (`ContextLanguageSwitchTarget`), and `QuestObjectivesLoader`
  /// subscribes to it in its constructor to re-read a course outline when the
  /// display language changes (#9151) — where the [noSuchMethod] null throws
  /// before the widget can build at all.
  @override
  final StreamController<LanguageUpdate> languageStream =
      StreamController<LanguageUpdate>.broadcast();

  /// The other half of that pair, and real for the same reason: a profile
  /// write reaches exactly one of the two, and the "app in target language"
  /// toggle — which changes no language but does change the resolved display
  /// one — arrives here. Nothing emits on either unless a test does.
  @override
  final StreamController<Profile> settingsUpdateStream =
      StreamController<Profile>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
