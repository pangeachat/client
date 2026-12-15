import 'dart:convert';

/// An invitation the visitor arrived with, ferried across the login bounce: a
/// seat (`<app>/<class code>?inv=<id>`, SpaceCodeRepo.pendingInvitation),
/// opened once after sign-in, or a teacher's own course
/// (`<app>/<claim code>?cinv=<id>`, SpaceCodeRepo.pendingCourseInvitation),
/// which its code claims as it joins.
class PendingInvitation {
  final String invitationId;

  /// The code on a teacher's claim link; null for a seat invitation.
  final String? claimCode;

  const PendingInvitation(this.invitationId, {this.claimCode});

  String encode() => jsonEncode({'id': invitationId, 'code': ?claimCode});

  /// Null for anything that is not an entry this class wrote.
  static PendingInvitation? decode(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // silent-ok: a corrupt or foreign storage value reads as no entry; the
      // reader clears it.
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final id = decoded['id'];
    final code = decoded['code'];
    return id is String && id.isNotEmpty
        ? PendingInvitation(id, claimCode: code is String ? code : null)
        : null;
  }
}
