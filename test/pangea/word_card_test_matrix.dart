import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_events.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// A [Matrix] host for pumping the word card. Skips `initMatrix()` and serves
/// what the card reads back through [MatrixState]: an analytics service that
/// never finishes initializing (so no database is opened) and drops the writes
/// an emoji selection makes, a subscription controller that shows gated
/// content, and a user controller with an L1 — plus an [accessToken] when a
/// test wants the card's repos to reach a `MockClient` rather than fail on the
/// missing token, and a [userController] for a test that needs more of the
/// learner than an L1.
class WordCardTestMatrix extends Matrix {
  const WordCardTestMatrix({
    super.key,
    required super.clients,
    required super.store,
    required super.child,
    this.accessToken,
    this.userController,
    this.emojiSaved,
    this.wordsAreNew = false,
  });

  final String? accessToken;

  /// Serves in place of the default learner, who has an L1 and no profile.
  final UserController? userController;

  /// Completes when a chosen emoji is saved, with whether it was, so a test can
  /// choose another one while the first is still saving. Null saves at once.
  final Future<bool> Function()? emojiSaved;

  /// Analytics that have loaded, for a learner who has used no word yet, and
  /// that announce the XP a word earns. The learner needs an L2 as well, from
  /// [userController].
  final bool wordsAreNew;

  @override
  MatrixState createState() => _WordCardTestMatrixState();
}

class _WordCardTestMatrixState extends MatrixState {
  late final AnalyticsDataService _service = _FakeAnalyticsDataService(
    (widget as WordCardTestMatrix).emojiSaved,
    wordsAreNew: (widget as WordCardTestMatrix).wordsAreNew,
  );

  @override
  // ignore: must_call_super
  void initState() {
    // `initMatrix` normally assigns this; the new-token lookup reads the
    // analytics service back through it.
    final host = widget as WordCardTestMatrix;
    MatrixState.pangeaController = _WordCardTestController(
      this,
      accessToken: host.accessToken,
      userController: host.userController,
    );
  }

  @override
  AnalyticsDataService get analyticsDataService => _service;
}

/// [FakePangeaController] plus the two controllers this surface reads back
/// through the static: the word card asks the subscription controller whether
/// to render its content, and the TTS path asks the user controller for the L2.
class _WordCardTestController implements PangeaController {
  _WordCardTestController(
    this.matrixState, {
    String? accessToken,
    UserController? userController,
  }) : _userController = userController,
       _delegate = FakePangeaController(
         userL1Code: 'en',
         accessToken: accessToken,
       );

  @override
  final MatrixState matrixState;

  final UserController? _userController;

  final PangeaController _delegate;

  @override
  UserController get userController =>
      _userController ?? _delegate.userController;

  @override
  final SubscriptionController subscriptionController =
      _FakeSubscriptionController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSubscriptionController implements SubscriptionController {
  @override
  bool get showSubscriptionGatedContent => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeAnalyticsDataService implements AnalyticsDataService {
  _FakeAnalyticsDataService(this._emojiSaved, {required this.wordsAreNew});

  final Future<bool> Function()? _emojiSaved;
  final bool wordsAreNew;
  final Set<ConstructIdentifier> _used = {};

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  late final AnalyticsUpdateService updateService = _FakeAnalyticsUpdateService(
    _emojiSaved,
    wordsAreNew ? updateDispatcher : null,
  );

  @override
  bool get isInitializing => !wordsAreNew;

  @override
  bool get isActiveAccount => true;

  @override
  bool hasUsedConstruct(ConstructIdentifier id) => _used.contains(id);

  @override
  Future<List<AnalyticsUpdateEvent>> updateLocalAnalytics(
    AnalyticsUpdate update,
    String language,
  ) async {
    _used.addAll(update.addedConstructs.map((use) => use.identifier));
    return [XPGainedEvent.fromUses(update.addedConstructs, 0, update.targetID)];
  }

  @override
  bool isConstructBlocked(ConstructIdentifier id) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Drops the two writes an emoji selection makes: its one-time XP, unless a
/// dispatcher is given to announce it, and the emoji itself.
class _FakeAnalyticsUpdateService implements AnalyticsUpdateService {
  _FakeAnalyticsUpdateService(this._emojiSaved, this._dispatcher);

  final Future<bool> Function()? _emojiSaved;
  final AnalyticsUpdateDispatcher? _dispatcher;

  @override
  Future<void> addAnalytics(
    String? targetID,
    List<OneConstructUse> newConstructs,
    String language, {
    bool forceUpdate = false,
  }) async => _dispatcher?.sendLocalAnalyticsUpdate(
    AnalyticsUpdate(newConstructs, targetID: targetID),
    language,
  );

  @override
  Future<bool> setLemmaInfo(
    ConstructIdentifier constructId, {
    String? emoji,
    String? meaning,
  }) async => await _emojiSaved?.call() ?? true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
