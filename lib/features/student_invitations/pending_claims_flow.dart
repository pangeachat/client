import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';

enum ClaimNoticeKind {
  claimed,
  pendingApproval,
  denied,
  notLive,
  alreadyClaimed,
  failed,
}

class ClaimNotice {
  final ClaimNoticeKind kind;

  /// The course the outcome is about, when the module named it; the shell
  /// shows that room's name.
  final String? roomId;

  const ClaimNotice(this.kind, {this.roomId});
}

/// The signed-in half of the student side (SPEC §4 Student, amendment
/// 2026-10-10 §1): open the seat invitation the visitor arrived with. No
/// student confirmation: the module claims on a verified address or a
/// teacher's grant. The one exception is an existing account invited to a
/// Protected course: it is asked first whether the course may manage it,
/// because the educator may have typed someone else's address
/// (managed-accounts.instructions.md).
///
/// A ferried invitation is TAKEN (cleared) before it is sent, so it is
/// opened at most once whatever happens next. A lost invitation is claimed
/// at the next sign-in when the account has the invited address, and the
/// link still works.
///
/// Side effects are injected, so this is unit-tested end to end against a
/// fake module.
class PendingClaimsFlow {
  final StudentInvitationApi api;
  final String accessToken;
  final void Function(ClaimNotice notice) notify;

  /// Reports a failure that is not one of the module's expected refusals.
  /// Callers must never pass ids or bodies along with it.
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// Asks whether the course [roomId] may manage the account: true to
  /// accept, false to decline, null when closed without an answer.
  final Future<bool?> Function(String? roomId) askConsent;

  /// Takes a student who declined out of the course [roomId], if they are
  /// already in it (an earlier class-code join): being in a Protected course
  /// means being managed. A link's own class-code join waits for the answer
  /// (CourseCodePage), so it never comes before the question.
  final Future<void> Function(String roomId) leaveCourse;

  const PendingClaimsFlow({
    required this.api,
    required this.accessToken,
    required this.notify,
    required this.askConsent,
    required this.leaveCourse,
    this.onError,
  });

  /// Whether a stored invitation is waiting to be opened.
  static bool get hasPendingClaim => SpaceCodeRepo.pendingInvitation != null;

  /// Fires when the `/` guard has just stored an invitation, so a consumer
  /// that is already mounted opens it even when the landing left the URL as
  /// it was: `/?inv=<id>` opened while on `/` strips back to `/`, which no
  /// navigation follows (the same trigger as DmInviteController's).
  static final ChangeNotifier pendingSignal = _Signal();

  static void signalPending() => (pendingSignal as _Signal).fire();

  /// The invitation a class link carried (`?inv=`), if one is waiting.
  ///
  /// False when the student did not consent to a Protected course managing
  /// the account: the link's class-code join must not run then, since that
  /// join would make the account managed without asking.
  Future<bool> consumeInvitation() async {
    final pending = SpaceCodeRepo.pendingInvitation;
    if (pending == null) return true;
    // Unsettled until the module answers: onboarding must not offer the
    // trial while the open is in flight (TrialInfoProvider).
    await SpaceCodeRepo.setSeatApprovalPending(true);
    await SpaceCodeRepo.clearPendingInvitationIf(pending.invitationId);
    // Set while a consent question has no answer: whatever happens then, the
    // code join must not run.
    var unanswered = false;
    try {
      var opened = await api.open(
        accessToken: accessToken,
        invitationId: pending.invitationId,
      );
      if (opened.outcome == OpenOutcome.needsConsent) {
        unanswered = true;
        // Stored again while the question is open, so a page reload asks
        // again instead of joining by code alone; taken once it is answered.
        await SpaceCodeRepo.setPendingInvitation(pending);
        final bool? agreed;
        try {
          agreed = await askConsent(opened.roomId);
        } finally {
          await SpaceCodeRepo.clearPendingInvitationIf(pending.invitationId);
        }
        if (agreed != true) {
          // Not joining through the invitation settles it: no seat is coming,
          // so the trial is not held back, and a choice is not a failure.
          await SpaceCodeRepo.setSeatApprovalPending(false);
          final roomId = opened.roomId;
          if (agreed == false && roomId != null) await leaveCourse(roomId);
          return false;
        }
        unanswered = false;
        opened = await api.open(
          accessToken: accessToken,
          invitationId: pending.invitationId,
          consent: true,
        );
        if (opened.outcome == OpenOutcome.needsConsent) {
          // The module asked again after the consent it asked for.
          throw StateError('An open asked for consent it had been given');
        }
      }
      // Kept while the teacher's approval is outstanding; any other answer
      // settles it. A failed open leaves it set: the outcome is unknown.
      await SpaceCodeRepo.setSeatApprovalPending(
        opened.outcome == OpenOutcome.pending,
      );
      notify(
        ClaimNotice(switch (opened.outcome) {
          OpenOutcome.claimed => ClaimNoticeKind.claimed,
          OpenOutcome.pending => ClaimNoticeKind.pendingApproval,
          OpenOutcome.denied => ClaimNoticeKind.denied,
          OpenOutcome.needsConsent => ClaimNoticeKind.failed,
        }, roomId: opened.roomId),
      );
    } on PangeaHttpException catch (e, s) {
      if (e.statusCode == 404) {
        await SpaceCodeRepo.setSeatApprovalPending(false);
        notify(const ClaimNotice(ClaimNoticeKind.notLive));
      } else if (e.detail == StudentInvitationApi.alreadyClaimedInCourse) {
        await SpaceCodeRepo.setSeatApprovalPending(false);
        notify(const ClaimNotice(ClaimNoticeKind.alreadyClaimed));
      } else {
        onError?.call(e, s);
        notify(const ClaimNotice(ClaimNoticeKind.failed));
      }
    } catch (e, s) {
      onError?.call(e, s);
      notify(const ClaimNotice(ClaimNoticeKind.failed));
    }
    return !unanswered;
  }
}

class _Signal extends ChangeNotifier {
  void fire() => notifyListeners();
}
