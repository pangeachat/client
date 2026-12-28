/// What the person's CMS contact has refused, as the Synapse module's
/// `contact_preferences` endpoint answers it for the account's confirmed
/// addresses.
class ContactPreferences {
  final Set<String> refused;
  final bool allOff;

  /// The address bounced or complained. Only the team can lift it.
  final bool suppressed;

  /// The team disabled the contact. Only the team can lift it.
  final bool disabled;

  const ContactPreferences({
    this.refused = const {},
    this.allOff = false,
    this.suppressed = false,
    this.disabled = false,
  });

  bool get undeliverable => suppressed || disabled;

  /// This record once the person has lifted a refusal from the app.
  ContactPreferences withoutRefusal(String category) => ContactPreferences(
    refused: {...refused}..remove(category),
    allOff: allOff,
    suppressed: suppressed,
    disabled: disabled,
  );

  ContactPreferences withoutAllOff() => ContactPreferences(
    refused: refused,
    suppressed: suppressed,
    disabled: disabled,
  );

  /// A field of the wrong shape throws: a state that cannot be read must not
  /// be shown as "nothing refused".
  factory ContactPreferences.fromJson(Map<String, Object?> json) {
    final refused = json['refused'];
    final allOff = json['all_off'];
    final suppressed = json['suppressed'];
    final disabled = json['disabled'];
    if (refused is! List ||
        refused.any((category) => category is! String) ||
        allOff is! bool ||
        suppressed is! bool ||
        disabled is! bool) {
      throw const FormatException('Malformed contact preferences');
    }
    return ContactPreferences(
      refused: refused.cast<String>().toSet(),
      allOff: allOff,
      suppressed: suppressed,
      disabled: disabled,
    );
  }
}
