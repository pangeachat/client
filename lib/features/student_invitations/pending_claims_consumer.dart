import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_flow.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The text a [ClaimNotice] shows. [courseName] is the course's name when
/// the app knows the room.
String claimNoticeText(L10n l10n, ClaimNotice notice, {String? courseName}) {
  final course = courseName ?? l10n.seatInviteYourCourse;
  return switch (notice.kind) {
    ClaimNoticeKind.claimed => l10n.seatInviteClaimed(course),
    ClaimNoticeKind.pendingApproval => l10n.seatInvitePendingApproval,
    ClaimNoticeKind.denied => l10n.seatInviteDenied,
    ClaimNoticeKind.notLive => l10n.seatInviteNotLive,
    ClaimNoticeKind.alreadyClaimed => l10n.seatInviteAlreadyClaimed,
    ClaimNoticeKind.failed => l10n.seatInviteFailed,
  };
}

/// The flow for the signed-in [client], with the app's snackbar and error
/// reporting.
PendingClaimsFlow pendingClaimsFlowFor(BuildContext context, Client client) {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = L10n.of(context);
  return PendingClaimsFlow(
    api: StudentInvitationApi(
      httpClient: client.httpClient,
      homeserver: client.homeserver!,
    ),
    accessToken: client.accessToken!,
    notify: (notice) {
      final roomId = notice.roomId;
      final room = roomId == null ? null : client.getRoomById(roomId);
      messenger.showSnackBarAnnounced(
        SnackBar(
          content: Text(
            claimNoticeText(
              l10n,
              notice,
              courseName: room?.getLocalizedDisplayname(),
            ),
          ),
        ),
      );
    },
    // Ids and bodies stay out: the error carries status + errcode.
    onError: _logError,
    askConsent: (roomId) => _askConsent(context, roomId),
    leaveCourse: (roomId) => _leaveCourse(context, client, roomId),
  );
}

/// The same question a course turned Protected asks
/// (ProtectedCoursePrompt). Declining keeps the student out of the course,
/// and takes out one who was already in it.
Future<bool?> _askConsent(BuildContext context, String? roomId) async {
  final l10n = L10n.of(context);
  final name = roomId == null
      ? l10n.course
      : (await protectedCourseNames(context, [roomId]))[roomId]!;
  if (!context.mounted) return null;
  final result = await showOkCancelAlertDialog(
    context: context,
    title: l10n.protectedAskedToManage(name),
    message: l10n.protectedDeclineLeaves(name),
    okLabel: l10n.accept,
    cancelLabel: l10n.decline,
    // The invitation is already taken from storage, so a dismissed question
    // would never be asked again: only Accept or Decline closes it.
    barrierDismissible: false,
  );
  return result == null ? null : result == OkCancelResult.ok;
}

Future<void> _leaveCourse(
  BuildContext context,
  Client client,
  String roomId,
) async {
  final room = client.getRoomById(roomId);
  if (room == null || room.membership != Membership.join) return;
  // They chose to leave, so the "removed from this course" notice must not
  // follow; undone if the leave failed.
  SpaceGoneGate.suppressFor(roomId);
  final left = await showFutureLoadingDialog(
    context: context,
    future: room.leaveSpace,
  );
  if (left.isError) {
    SpaceGoneGate.unsuppressFor(roomId);
    return;
  }
  if (!context.mounted) return;
  // Off the course they just left, if it is the one on screen.
  final router = GoRouter.maybeOf(context);
  if (router != null &&
      activeSpaceIdFor(router.routeInformationProvider.value.uri) == roomId) {
    router.go(WorkspaceNav.clearAll());
  }
}

void _logError(Object e, StackTrace s) => ErrorHandler.logError(
  e: e,
  s: s,
  data: const {'feature': 'student_invitations'},
);

/// Headless shell resident (like DmInviteFerryConsumer) for the student side
/// after sign-in: opens a stored seat invitation and shows what happened.
/// Mounted by the workspace shell, so it runs exactly when signed in with the
/// map up. Waits while a coded join is in progress on screen, and tries
/// again on every workspace navigation and whenever the `/` guard stores an
/// invitation (PendingClaimsFlow.pendingSignal), since that landing can
/// leave the URL unchanged. Renders nothing.
///
/// No choreo call waits for it: the module already claims an invitation
/// whose address the account has verified when the account signs in, and
/// choreo activates a claimed seat before it considers a trial.
class PendingClaimsConsumer extends StatefulWidget {
  final Uri uri;
  const PendingClaimsConsumer({super.key, required this.uri});

  @override
  State<PendingClaimsConsumer> createState() => _PendingClaimsConsumerState();
}

class _PendingClaimsConsumerState extends State<PendingClaimsConsumer> {
  static bool _running = false;

  @override
  void initState() {
    super.initState();
    PendingClaimsFlow.pendingSignal.addListener(_tryConsume);
    _tryConsume();
  }

  @override
  void didUpdateWidget(covariant PendingClaimsConsumer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) _tryConsume();
  }

  @override
  void dispose() {
    PendingClaimsFlow.pendingSignal.removeListener(_tryConsume);
    super.dispose();
  }

  /// Post-frame, so the open runs against a built shell. The signal can
  /// arrive on an idle app, where no frame is coming to run the callback, so
  /// one is requested.
  void _tryConsume() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _consume());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _consume() async {
    if (!mounted || _running || !PendingClaimsFlow.hasPendingClaim) return;
    // The auto-submitting class-code join is on screen: it opens the
    // invitation itself, before it joins (CourseCodePage).
    if (joinCodeFor(widget.uri) != null) return;
    final client = Matrix.of(context).client;
    if (!client.isLogged() ||
        client.homeserver == null ||
        client.accessToken == null) {
      return;
    }
    _running = true;
    try {
      await pendingClaimsFlowFor(context, client).consumeInvitation();
    } catch (e, s) {
      _logError(e, s);
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
