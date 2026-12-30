// Flutter imports:

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/class_code_notice.dart';
import 'package:fluffychat/routes/home/login/tos_indicator.dart';
import 'package:fluffychat/routes/home/p_sso_button.dart';
import 'package:fluffychat/routes/home/pangea_logo_svg.dart';
import 'package:fluffychat/routes/home/sso_provider_enum.dart';
import 'signup.dart';

class SignupPageView extends StatelessWidget {
  final SignupPageController controller;
  const SignupPageView(this.controller, {super.key});

  bool validator() {
    return controller.formKey.currentState?.validate() ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final joinCode = SpaceCodeRepo.pendingJoinCode;
    final invitation = SpaceCodeRepo.arrivedInvitation;
    // Keyed, so a reorder keeps the state of a sign-in in progress.
    final methods = [
      PangeaSsoButton(
        key: const ValueKey(SSOProvider.apple),
        provider: SSOProvider.apple,
      ),
      PangeaSsoButton(
        key: const ValueKey(SSOProvider.google),
        provider: SSOProvider.google,
      ),
      ElevatedButton(
        onPressed: () => context.go('/home/signup/email'),
        style: ElevatedButton.styleFrom(
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
        ),
        child: Row(
          spacing: 8.0,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ExcludeSemantics(
              child: PangeaLogoSvg(
                width: 20,
                forceColor: theme.colorScheme.onPrimary,
              ),
            ),
            Text(L10n.of(context).withEmail),
          ],
        ),
      ),
    ];
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).signUp),
      child: Form(
        key: controller.formKey,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: true,
            title: SizedBox(
              width: 600,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  BackButton(onPressed: Navigator.of(context).pop),
                  ExcludeSemantics(child: Text(L10n.of(context).signUp)),
                  const SizedBox(width: 40.0),
                ],
              ),
            ),
            automaticallyImplyLeading: false,
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300, maxHeight: 600),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SingleChildScrollView(
                  child: Column(
                    spacing: 16.0,
                    children: [
                      if (invitation != null)
                        InvitationNotice(
                          key: ValueKey(invitation.invitationId),
                          pending: invitation,
                          place: InvitationNoticePlace.signup,
                          api: controller.widget.invitationApi,
                          onDropped: controller.onInvitationDropped,
                          fallback: joinCode == null
                              ? const SizedBox.shrink()
                              : ClassCodeNotice(code: joinCode),
                        )
                      else if (joinCode != null)
                        ClassCodeNotice(code: joinCode),
                      Text(
                        L10n.of(context).signupOption,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (controller.prevInfo != null)
                        MergeSemantics(
                          child: RichText(
                            textScaler: MediaQuery.textScalerOf(context),
                            text: TextSpan(
                              style: TextStyle(
                                color: theme.colorScheme.onSurface,
                              ),
                              children: [
                                TextSpan(
                                  text: L10n.of(context).welcomeBackLogin(
                                    controller.prevInfo!.method.label(
                                      L10n.of(context),
                                    ),
                                  ),
                                ),
                                TextSpan(text: ' '),
                                TextSpan(
                                  text: L10n.of(context).clickToLogin,
                                  style: TextStyle(
                                    color: theme.colorScheme.primary,
                                    decoration: TextDecoration.underline,
                                  ),
                                  recognizer: TapGestureRecognizer()
                                    ..onTap = () {
                                      context.go('/home/login');
                                    },
                                ),
                              ],
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      // Someone invited should use the invited address: email
                      // first, and Apple, which can hide it, last.
                      ...(invitation == null ? methods : methods.reversed),
                      // A claim link needs no approval, whatever the address.
                      if (invitation != null && invitation.claimCode == null)
                        Text(
                          L10n.of(context).seatInviteAppleApprovalNote,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: TOSIndicator(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
