import 'dart:async';

import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/subscription/enums/subscription_paywall_status_enum.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import '../fake_pangea_controller.dart';

/// A learner who is subscribed, has both languages, and has the tools on:
/// everything `requestWritingAssistance` checks before it runs a check, so the
/// only thing that can stop it here is the session's play choice.
class ReadyPangeaController extends FakePangeaController {
  /// [subscription] replaces the subscribed learner, for a test of one who
  /// is not.
  ReadyPangeaController(
    Client client, {
    bool loggedIn = true,
    SubscriptionController? subscription,
  }) : _user = _ReadyUser(client, loggedIn),
       _subscription = subscription ?? _SubscribedSubscription(),
       super(client: client);

  final _ReadyUser _user;
  final SubscriptionController _subscription;

  @override
  UserController get userController => _user;

  @override
  SubscriptionController get subscriptionController => _subscription;
}

class _SubscribedSubscription implements SubscriptionController {
  @override
  bool get showSubscriptionGatedContent => true;

  @override
  bool get shouldShowPaywall => false;

  @override
  SubscriptionPaywallStatus get paywallStatus =>
      SubscriptionPaywallStatus.subscribed;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ReadyUser implements UserController {
  _ReadyUser(this.client, this.loggedIn);

  /// Whether the learner has an access token, so a request can go out.
  final bool loggedIn;

  @override
  final Client client;

  @override
  final LanguageModel userL1 = LanguageModel(
    langCode: 'en',
    displayName: 'English',
  );

  @override
  final LanguageModel userL2 = LanguageModel(
    langCode: 'es',
    displayName: 'Spanish',
  );

  @override
  final Completer<void> initCompleter = Completer<void>()..complete();

  @override
  bool get languagesSet => true;

  @override
  Profile get profile => Profile(userSettings: UserSettings());

  @override
  String? get userL1Code => 'en';

  @override
  String? get userL2Code => 'es';

  @override
  String get accessToken =>
      loggedIn ? 'test-token' : throw const NotLoggedInException();

  @override
  bool isToolEnabled(ToolSetting setting) => true;

  @override
  bool inTrialWindow({int trialDays = 7}) => false;

  @override
  final StreamController<LanguageUpdate> languageStream =
      StreamController<LanguageUpdate>.broadcast();

  @override
  final StreamController<Profile> settingsUpdateStream =
      StreamController<Profile>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
