import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart' show Client;

import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_tts_listening_probe.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A probe that records what `tryToSpeak` did to it.
///
/// The measurement's bracketing moved OUT of the call sites and INTO
/// `tryToSpeak` (#104), so "the caller remembered to close it" stopped being a
/// per-site property and became one guarantee to pin. This counts the three
/// transitions so the guarantee is asserted rather than assumed.
class SpyProbe extends DosageTtsListeningProbe {
  SpyProbe({
    super.buffer,
    super.now,
    super.category = DosageListeningCategory.autoRead,
    // Defaults to a real room; the roomless surfaces pass null explicitly,
    // which is the whole point of the argument being nullable AND required.
    super.roomId = '!room:example.org',
  }) : super(
         userId: () => '@learner:example.org',
         accessToken: () => 'syt_token',
       );

  int starts = 0;
  int aborts = 0;
  int finishes = 0;

  @override
  void started() {
    starts++;
    super.started();
  }

  @override
  void aborted() {
    aborts++;
    super.aborted();
  }

  @override
  void finish() {
    finishes++;
    super.finish();
  }
}

/// A controller complete enough for playback to actually REACH a route,
/// rather than throwing in setup like `FakePangeaController` does.
///
/// Three things stand between `tryToSpeak` and a route that plays, and all
/// three read off the controller: the shared audio player it stops first, the
/// per-surface tool setting that gates the use case, and the subscription flag
/// the routing decision reads. A test that stops short of the route can only
/// ever assert what happens when nothing plays.
///
/// Unsubscribed by default: the device route is the one reachable without a
/// network, and staying off the paid route is what keeps a test hermetic. Pass
/// [subscribed] (and run under an `http.runWithClient` MockClient) to let the
/// backend route be reached. A test that speaks a message passes [client], which
/// finds the message's room, and [userL2], which decides what is read aloud,
/// and [isToolEnabled] to turn a setting off; every setting is on otherwise.
class PlayablePangeaController implements PangeaController {
  PlayablePangeaController({
    bool subscribed = false,
    Client? client,
    LanguageModel? userL2,
    bool Function(ToolSetting)? isToolEnabled,
  }) : subscriptionController = _SubscriptionFlag(subscribed),
       userController = _EnabledUserController(userL2, isToolEnabled),
       matrixState = _NoPlayerMatrixState(client);

  @override
  final UserController userController;

  @override
  final SubscriptionController subscriptionController;

  @override
  final MatrixState matrixState;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _EnabledUserController implements UserController {
  _EnabledUserController(this.userL2, this._isToolEnabled);

  final bool Function(ToolSetting)? _isToolEnabled;

  @override
  final LanguageModel? userL2;

  @override
  bool isToolEnabled(ToolSetting setting) =>
      _isToolEnabled?.call(setting) ?? true;

  @override
  String? get userL1Code => 'en';

  /// A token, so a backend request gets past `BaseRepo` and reaches whatever
  /// `http.Client` the test installed.
  @override
  String get accessToken => 'test-token';

  @override
  Completer<void> initCompleter = Completer<void>();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SubscriptionFlag implements SubscriptionController {
  _SubscriptionFlag(this._subscribed);
  final bool _subscribed;

  @override
  bool get showSubscriptionGatedContent => _subscribed;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A shared audio player that is simply absent, which is what `tryToSpeak`
/// stopping it before every request has to tolerate.
class _NoPlayerMatrixState implements MatrixState {
  _NoPlayerMatrixState(this._client);

  final Client? _client;

  @override
  Client get client => _client ?? noSuchMethod(Invocation.getter(#client));

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_NoPlayerMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
