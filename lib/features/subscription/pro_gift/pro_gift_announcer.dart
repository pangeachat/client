import 'package:flutter/material.dart';

import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcements.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_notice.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that tells an account, once for each gift, that it
/// was given Pro: confetti and a notice saying who gave it and until when
/// (subscriptions.instructions.md § Managing a subscription). The workspace
/// shell mounts it, so it never runs during onboarding, whose last page
/// announces a new account's gift.
class ProGiftAnnouncer extends StatefulWidget {
  const ProGiftAnnouncer({super.key});

  @override
  State<ProGiftAnnouncer> createState() => _ProGiftAnnouncerState();
}

class _ProGiftAnnouncerState extends State<ProGiftAnnouncer> {
  /// One announcement at a time across shells: a status change while the
  /// notice is up must not open a second.
  static bool _running = false;

  final _subscription =
      MatrixState.pangeaController.subscriptionController.state;

  @override
  void initState() {
    super.initState();
    _subscription.addListener(_tryAnnounce);
    _tryAnnounce();
  }

  @override
  void dispose() {
    _subscription.removeListener(_tryAnnounce);
    super.dispose();
  }

  /// Post-frame, so the notice opens over a built shell. The status can load
  /// on an idle app, where no frame is coming, so one is requested.
  void _tryAnnounce() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _announce() async {
    final state = _subscription.value;
    if (!mounted || _running || state is! SubscriptionActive) return;
    final client = Matrix.of(context).client;
    if (!client.isLogged()) return;

    _running = true;
    try {
      final gifts = await client.unannouncedProGifts(state.response);
      if (gifts.isEmpty) return;
      // Recorded before it shows, so an app closed on the notice does not
      // repeat it; a failed save shows nothing, and the next open tries again.
      await client.markProGiftsAnnounced(gifts);
      if (!mounted) return;
      ProGiftNotice.celebrate(context);
      await showDialog<void>(
        context: context,
        builder: (_) => ProGiftDialog(gifts: gifts),
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
