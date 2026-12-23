import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcements.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_notice.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that tells an account, once for each gift, that it
/// was given Pro: confetti and a notice saying who gave it and until when
/// (subscriptions.instructions.md § Managing a subscription). The workspace
/// shell mounts it, so it never runs during onboarding, whose last page
/// announces a new account's gift.
class ProGiftAnnouncer extends StatefulWidget {
  /// The app's own subscription state and signed-in client unless a test
  /// gives its own.
  final ValueListenable<SubscriptionState>? subscription;
  final Client? client;

  const ProGiftAnnouncer({super.key, this.subscription, this.client});

  @override
  State<ProGiftAnnouncer> createState() => _ProGiftAnnouncerState();
}

class _ProGiftAnnouncerState extends State<ProGiftAnnouncer> {
  late final ValueListenable<SubscriptionState> _subscription =
      widget.subscription ??
      MatrixState.pangeaController.subscriptionController.state;

  RunWhenUnblocked? _gate;

  /// A check is reading the account's record or its notice is up.
  bool _running = false;

  /// The status changed during a check, so it is checked once more after.
  bool _changedMeanwhile = false;

  @override
  void initState() {
    super.initState();
    _subscription.addListener(_onStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onStatus());
  }

  @override
  void dispose() {
    _subscription.removeListener(_onStatus);
    _gate?.dispose();
    super.dispose();
  }

  /// One dialog at a time: a tutorial running or queued, or another dialog
  /// open, is waited for, as the shell's other prompts do.
  bool get _mustWait =>
      !MatrixState.tutorialOverlayController.isIdle || OpenDialogs.instance.any;

  void _onStatus() {
    if (!mounted) return;
    if (_running) {
      _changedMeanwhile = true;
      return;
    }
    if (_subscription.value is! SubscriptionActive) return;
    _running = true;
    _whenUnblocked(_announce);
  }

  void _whenUnblocked(Future<void> Function() run) {
    _gate?.dispose();
    _gate = RunWhenUnblocked(
      blocked: () => !mounted || _mustWait,
      retry: Listenable.merge([
        MatrixState.tutorialOverlayController.sequenceEnded,
        OpenDialogs.instance,
      ]),
      run: run,
    )..start();
  }

  Future<void> _announce() async {
    var waitingAgain = false;
    try {
      final state = _subscription.value;
      final client = widget.client ?? Matrix.of(context).client;
      if (state is! SubscriptionActive || !client.isLogged()) return;

      final gifts = await client.unannouncedProGifts(state.response);
      if (gifts.isEmpty || !mounted) return;
      // A tutorial or dialog that started during the read is waited for,
      // not covered, and the record is read again after it.
      if (_mustWait) {
        waitingAgain = true;
        _whenUnblocked(_announce);
        return;
      }
      // Recorded as the notice opens, never before: a gift recorded and
      // not shown would be lost. A save that fails repeats the notice on
      // the next open.
      unawaited(
        client
            .markProGiftsAnnounced(gifts)
            .catchError(
              (Object e, StackTrace s) =>
                  ErrorHandler.logError(e: e, s: s, data: {}),
            ),
      );
      ProGiftNotice.celebrate(context);
      await showDialog<void>(
        context: context,
        builder: (_) => ProGiftDialog(gifts: gifts),
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    } finally {
      if (!waitingAgain) _finish();
    }
  }

  void _finish() {
    _running = false;
    if (!_changedMeanwhile) return;
    _changedMeanwhile = false;
    _onStatus();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
