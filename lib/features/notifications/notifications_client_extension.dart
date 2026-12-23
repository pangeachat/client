import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/notifications/communication_preferences.dart';
import 'package:fluffychat/features/notifications/contact_preferences.dart';
import 'package:fluffychat/features/notifications/contact_preferences_extension.dart';
import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/features/notifications/email_preferences.dart';
import 'package:fluffychat/features/notifications/email_pusher_changes.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension NotificationsExtension on Client {
  static const _legacyEmailSettingKey = 'enable_email_notifs';

  /// Both records of what the person refused, for the settings screen. Any
  /// failed read throws: a kind of email must not show as on when it may be
  /// off.
  Future<EmailPreferences> get emailPreferences async {
    try {
      final addresses = await _emailAddresses();
      return EmailPreferences(
        addresses: addresses,
        account: await _fetchCommunicationPreferences(),
        contact: addresses.isEmpty
            ? const ContactPreferences()
            : await getContactPreferences(),
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'client_user_id': userID});
      rethrow;
    }
  }

  /// Whether the account is an admin of a course.
  bool get administersACourse =>
      rooms.any((room) => room.isSpace && room.isRoomAdmin);

  /// Turning a kind on lifts the contact's refusal first: if that fails the
  /// account is left as it was, so the switch still reads off.
  Future<void> setEmailCategoryEnabled(
    EmailCategory category,
    bool enabled, {
    required EmailPreferences current,
  }) async {
    if (enabled && current.contactRefuses(category)) {
      await clearContactRefusal(category);
    }
    if (category == EmailCategory.missedMessage) {
      await setMissedMessageEmailsEnabled(enabled);
      return;
    }
    final account = await _fetchCommunicationPreferences();
    if (account.refused.contains(category.wireName) != enabled) return;
    await _storeCommunicationPreferences(
      account.withCategoryRefused(category.wireName, !enabled, DateTime.now()),
    );
  }

  /// The pause is the store's `all_off`. Lifting it lifts the contact's too,
  /// in the same order as a single kind.
  Future<void> setEmailPaused(
    bool paused, {
    required EmailPreferences current,
  }) async {
    if (!paused && current.contact.allOff) {
      await clearContactAllOff();
    }
    final account = await _fetchCommunicationPreferences();
    if (account.allOff == paused) return;
    await _storeCommunicationPreferences(
      account.withAllOff(paused, DateTime.now()),
    );
  }

  Future<void> setMissedMessageEmailsEnabled(bool enabled) async {
    await _recordMissedMessageEmailChoice(enabled);
    await _applyEmailPushers(enabled);
  }

  /// Makes the email pushers follow the stored choice, which the emailed
  /// unsubscribe link and other devices change without this client.
  Future<void> syncEmailPushers() async {
    final preferences = await _fetchCommunicationPreferences();
    await _applyEmailPushers(!preferences.refusesMissedMessageEmail);
  }

  /// Carries an opt-out made before the shared store existed into it, then
  /// clears the old event so the carry happens once.
  Future<void> migrateLegacyEmailSetting() async {
    final legacy =
        accountData[PangeaEventTypes.legacyNotificationSettings]?.content;
    if (legacy == null || legacy.isEmpty) return;
    if (legacy[_legacyEmailSettingKey] == false) {
      await _recordMissedMessageEmailChoice(false);
    }
    await setAccountData(
      userID!,
      PangeaEventTypes.legacyNotificationSettings,
      {},
    );
  }

  Future<void> _recordMissedMessageEmailChoice(bool enabled) async {
    final current = await _fetchCommunicationPreferences();
    if (current.refusesMissedMessageEmail != enabled) return;
    await _storeCommunicationPreferences(
      current.withMissedMessageEmailRefused(!enabled, DateTime.now()),
    );
  }

  Future<void> _storeCommunicationPreferences(
    CommunicationPreferences preferences,
  ) => setAccountData(
    userID!,
    PangeaEventTypes.communicationPreferences,
    preferences.toJson(),
  );

  Future<void> _applyEmailPushers(bool emailsEnabled) async {
    final changes = EmailPusherChanges.toMatch(
      emailsEnabled: emailsEnabled,
      addresses: await _emailAddresses(),
      pushers: await getPushers() ?? [],
    );
    for (final address in changes.addressesToAdd) {
      await postPusher(EmailPusherChanges.pusherFor(address));
    }
    for (final pusher in changes.pushersToRemove) {
      await deletePusher(pusher);
    }
  }

  Future<Set<String>> _emailAddresses() async =>
      ((await getAccount3PIDs()) ?? [])
          .where((p) => p.medium == ThirdPartyIdentifierMedium.email)
          .map((p) => p.address)
          .toSet();

  /// Read from the server, not the synced copy, so a write merges onto the
  /// latest refusals.
  Future<CommunicationPreferences> _fetchCommunicationPreferences() async {
    try {
      return CommunicationPreferences.fromJson(
        await getAccountData(
          userID!,
          PangeaEventTypes.communicationPreferences,
        ),
      );
    } on MatrixException catch (e) {
      // silent-ok: no refusal has been recorded yet; other failures rethrow.
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      return const CommunicationPreferences();
    }
  }
}
