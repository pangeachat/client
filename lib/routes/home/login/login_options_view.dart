import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/class_code_notice.dart';
import 'package:fluffychat/routes/home/login/environment_switcher.dart';
import 'package:fluffychat/routes/home/login/login.dart';
import 'package:fluffychat/routes/home/login/tos_indicator.dart';
import 'package:fluffychat/routes/home/p_sso_button.dart';
import 'package:fluffychat/routes/home/pangea_logo_svg.dart';
import 'package:fluffychat/routes/home/sso_provider_enum.dart';
import 'package:fluffychat/routes/home/store_login_method_repo.dart';

class LoginOptionsView extends StatefulWidget {
  final LoginController controller;

  const LoginOptionsView(this.controller, {super.key});

  @override
  State<LoginOptionsView> createState() => LoginOptionsViewState();
}

class LoginOptionsViewState extends State<LoginOptionsView> {
  PreviousLoginInfo? _prevInfo;

  @override
  void initState() {
    super.initState();
    _setPreviousLoginMethod();
  }

  Future<void> _setPreviousLoginMethod() async {
    final loginMethod = await LoginMethodRepo.getStoredLoginMethod();
    if (!mounted) return;
    if (loginMethod != null) {
      setState(() => _prevInfo = loginMethod);
    }
  }

  double _buttonOpacity(LoginMethod method) => _prevInfo == null
      ? 1.0
      : _prevInfo!.method == method
      ? 1.0
      : 0.6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final joinCode = SpaceCodeRepo.pendingJoinCode;
    final invitation = SpaceCodeRepo.arrivedInvitation;
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).login),
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          title: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                BackButton(onPressed: Navigator.of(context).pop),
                ExcludeSemantics(child: Text(L10n.of(context).login)),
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
                        place: InvitationNoticePlace.login,
                        api: widget.controller.widget.invitationApi,
                        fallback: joinCode == null
                            ? const SizedBox.shrink()
                            : ClassCodeNotice(code: joinCode),
                      )
                    else if (joinCode != null)
                      ClassCodeNotice(code: joinCode),
                    EnvironmentSwitcherTapTarget(
                      child: Semantics(
                        container: true,
                        child: Text(
                          L10n.of(context).loginToAccount,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    if (_prevInfo != null)
                      Semantics(
                        container: true,
                        child: Text(
                          L10n.of(context).welcomeBackLogin(
                            _prevInfo!.method.label(L10n.of(context)),
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    Opacity(
                      opacity: _buttonOpacity(LoginMethod.apple),
                      child: PangeaSsoButton(
                        provider: SSOProvider.apple,
                        title: "Apple",
                      ),
                    ),
                    Opacity(
                      opacity: _buttonOpacity(LoginMethod.google),
                      child: PangeaSsoButton(
                        provider: SSOProvider.google,
                        title: "Google",
                      ),
                    ),
                    Opacity(
                      opacity: _buttonOpacity(LoginMethod.email),
                      child: ElevatedButton(
                        onPressed: () => context.go('/home/login/email'),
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
                                forceColor: Theme.of(
                                  context,
                                ).colorScheme.onPrimary,
                              ),
                            ),
                            Text(L10n.of(context).email),
                          ],
                        ),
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
    );
  }
}
