import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/home/join_course_badge.dart';

/// Which page the invitation card is on, which picks a teacher's line: the
/// welcome screen suggests the address to sign up or log in with, and the
/// sign-up and login pages name the address the course was set up for. None
/// says another address cannot claim: any account that uses the claim link
/// gets the course (knock-with-code § Claiming a course); the address matters
/// when the link is lost.
enum InvitationNoticePlace { welcome, signup, login }

/// The invitation card on the welcome, sign-up and login pages (SPEC §4
/// Student 3): the course name and invited address from the public hint, so a student
/// signs in with the address their teacher invited, and a teacher who opened a
/// claim link with the one the course was requested from. Nothing is sent from
/// here; a seat invitation is opened after sign-in.
///
/// An invitation the module no longer knows (withdrawn, used) is dropped,
/// and [fallback] (the class code card) shows instead: the class code still
/// joins.
class InvitationNotice extends StatefulWidget {
  final PendingInvitation pending;
  final StudentInvitationApi? api;
  final Widget fallback;

  /// Called once the invitation has been dropped, so the page can stop
  /// treating the visitor as invited.
  final VoidCallback? onDropped;

  final InvitationNoticePlace place;

  const InvitationNotice({
    super.key,
    required this.pending,
    this.place = InvitationNoticePlace.signup,
    this.api,
    this.fallback = const SizedBox.shrink(),
    this.onDropped,
  });

  @override
  State<InvitationNotice> createState() => _InvitationNoticeState();
}

class _InvitationNoticeState extends State<InvitationNotice> {
  late final StudentInvitationApi _api =
      widget.api ?? StudentInvitationApi.signedOut();

  InvitationHint? _hint;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _loadHint();
  }

  Future<void> _loadHint() async {
    try {
      final hint = await _api.hint(widget.pending);
      if (mounted) setState(() => _hint = hint);
    } on PangeaHttpException catch (e, s) {
      if (e.statusCode != 404) {
        _keepWithoutHint(e, s);
        return;
      }
      await SpaceCodeRepo.clearPendingInvitationIf(widget.pending.invitationId);
      if (!mounted) return;
      setState(() => _gone = true);
      widget.onDropped?.call();
    } catch (e, s) {
      _keepWithoutHint(e, s);
    }
  }

  /// The card still shows, and the open after sign-in decides. Reported,
  /// because without the hint nothing tells the student which address to use.
  void _keepWithoutHint(Object e, StackTrace s) {
    logInvitationError(e, s);
    if (mounted) setState(() => _hint = const InvitationHint());
  }

  /// An address of common length, laid out unseen while the hint loads.
  static const _standInAddress = 'firstname.lastname@school.edu';

  /// The line under the course name: a student's seat names the address
  /// their teacher invited, and a teacher's claim link the one the course
  /// was requested from.
  String _line(L10n l10n, String email) => widget.pending.claimCode == null
      ? l10n.seatInviteEmailHint(email)
      : switch (widget.place) {
          InvitationNoticePlace.welcome => l10n.courseInviteWelcomeHint(email),
          InvitationNoticePlace.signup ||
          InvitationNoticePlace.login => l10n.courseInviteSetUpForHint(email),
        };

  @override
  Widget build(BuildContext context) {
    if (_gone) return widget.fallback;
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final hint = _hint;
    final invitedEmail = hint?.invitedEmail;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 12.0),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          spacing: 12.0,
          children: [
            const JoinCourseBadge(size: 40.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2.0,
                children: [
                  Text(
                    l10n.seatInviteTitle(
                      hint?.courseName ?? l10n.seatInviteYourCourse,
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  // While the hint loads, the line's room is kept with a
                  // stand-in address, so the card keeps its height when the
                  // answer comes and what sits around it stays put: on the
                  // welcome screen, the carousel it would otherwise push out.
                  if (hint == null || invitedEmail != null)
                    Visibility(
                      visible: hint != null,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: Text(
                        _line(l10n, invitedEmail ?? _standInAddress),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
