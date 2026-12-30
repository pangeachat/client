import 'package:intl/intl.dart';

import 'package:fluffychat/features/subscription/enums/subscription_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Who gave an account Pro it did not pay for. A seat comes from a teacher's
/// class; the status does not say which course, so none is named. Every comp
/// (a hand grant, a promise to an email, a free-year code, a conference gift)
/// comes from Pangea Chat.
enum ProGiver {
  teacher,
  pangeaChat;

  /// Null for access nobody gave: a paid plan was chosen, and onboarding
  /// covers the trial.
  static ProGiver? of(SubscriptionType? type) => switch (type) {
    SubscriptionType.seat => ProGiver.teacher,
    SubscriptionType.comp => ProGiver.pangeaChat,
    SubscriptionType.paid || SubscriptionType.trial || null => null,
  };

  String line(L10n l10n) => switch (this) {
    ProGiver.teacher => l10n.proGiftFromTeacher,
    ProGiver.pangeaChat => l10n.proGiftFromPangeaChat,
  };
}

/// Pro an account was given, as the one-time notice tells it
/// (subscriptions.instructions.md § Managing a subscription).
class ProGift {
  /// The grant's entitlement, which is what "announced once" is kept by: a
  /// grant renewed or extended on the same ref is not announced again.
  final String entitlementRef;
  final ProGiver giver;

  /// Null for a gift with no end.
  final DateTime? endsAt;

  const ProGift({
    required this.entitlementRef,
    required this.giver,
    required this.endsAt,
  });

  String endLine(L10n l10n) {
    final endsAt = this.endsAt;
    return endsAt == null
        ? l10n.proGiftNoEnd
        : l10n.proGiftUntil(
            // The same day the plan card shows, which does not convert the
            // server's time either.
            DateFormat.yMMMd(l10n.localeName).format(endsAt),
          );
  }
}
