import 'package:fluffychat/features/notifications/communication_preferences.dart';
import 'package:fluffychat/features/notifications/contact_preferences.dart';
import 'package:fluffychat/features/notifications/email_category.dart';

/// A person's email preferences as the settings screen shows them: the
/// account's own switches joined with what their contact refused, since a
/// refusal in either record stops that kind of email.
class EmailPreferences {
  final Set<String> addresses;
  final CommunicationPreferences account;
  final ContactPreferences contact;

  const EmailPreferences({
    required this.addresses,
    required this.account,
    required this.contact,
  });

  bool get hasAddress => addresses.isNotEmpty;

  bool get undeliverable => contact.undeliverable;

  bool get paused => account.allOff || contact.allOff;

  /// The person's own choice for [category], whatever the pause says.
  bool isChosen(EmailCategory category) =>
      !account.refused.contains(category.wireName) && !contactRefuses(category);

  /// Whether email of [category] is sent.
  bool isSent(EmailCategory category) =>
      isChosen(category) && !(paused && category.coveredByPause);

  bool contactRefuses(EmailCategory category) =>
      category.contactCanRefuse && contact.refused.contains(category.wireName);

  /// What these preferences become once a change to [category] is saved, so
  /// the screen can show the change before the server answers.
  EmailPreferences withCategoryChosen(EmailCategory category, bool enabled) =>
      EmailPreferences(
        addresses: addresses,
        account: account.withCategoryRefused(
          category.wireName,
          !enabled,
          DateTime.now(),
        ),
        contact: enabled ? contact.withoutRefusal(category.wireName) : contact,
      );

  EmailPreferences withPaused(bool paused) => EmailPreferences(
    addresses: addresses,
    account: account.withAllOff(paused, DateTime.now()),
    contact: paused ? contact : contact.withoutAllOff(),
  );
}
