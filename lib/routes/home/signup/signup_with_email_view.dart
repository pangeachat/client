// Flutter imports:

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'signup.dart';

class SignupWithEmailView extends StatelessWidget {
  final SignupPageController controller;
  const SignupWithEmailView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final invitedEmail = controller.invitedEmail;
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).signUpWithEmail),
      child: Form(
        key: controller.formKey,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: true,
            title: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  BackButton(onPressed: Navigator.of(context).pop),
                  ExcludeSemantics(
                    child: Text(L10n.of(context).signUpWithEmail),
                  ),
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
                  // Inside the scroll view, so the first field's floating label,
                  // which sits above its border, is not clipped.
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  child: Column(
                    spacing: 24.0,
                    children: [
                      TextFormField(
                        decoration: InputDecoration(
                          labelText: L10n.of(context).yourUsername,
                        ),
                        textInputAction: TextInputAction.next,
                        validator: (text) {
                          if (text == null || text.isEmpty) {
                            return L10n.of(context).pleaseChooseAUsername;
                          }
                          return null;
                        },
                        controller: controller.usernameController,
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(128),
                        ],
                      ),
                      TextFormField(
                        textInputAction: TextInputAction.next,
                        keyboardType: TextInputType.emailAddress,
                        validator: controller.emailTextFieldValidator,
                        controller: controller.emailController,
                        decoration: InputDecoration(
                          labelText: L10n.of(context).yourEmail,
                          helper: invitedEmail == null
                              ? null
                              : _InvitedEmailNote(
                                  invitedEmail: invitedEmail,
                                  isInvited: controller.emailIsInvited,
                                  differs: controller.emailDiffersFromInvited,
                                  otherEmailMessage: controller
                                      .otherEmailMessage(L10n.of(context)),
                                ),
                        ),
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(254),
                        ],
                      ),
                      TextFormField(
                        textInputAction: TextInputAction.done,
                        obscureText: !controller.showPassword,
                        validator: controller.password1TextFieldValidator,
                        controller: controller.passwordController,
                        onFieldSubmitted: controller.enableSignUp
                            ? controller.signup
                            : null,
                        decoration: InputDecoration(
                          labelText: L10n.of(context).password,
                          suffixIcon: IconButton(
                            tooltip: L10n.of(context).showPassword,
                            icon: Icon(
                              controller.showPassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            onPressed: controller.toggleShowPassword,
                          ),
                          isDense: true,
                        ),
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(128),
                        ],
                      ),
                      // What the homeserver rejected the last attempt for, in the
                      // form rather than in an error dialog (#8370). A live region
                      // so it is announced when it appears.
                      if (controller.signupError != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            controller.signupError!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ElevatedButton(
                        onPressed: controller.enableSignUp
                            ? controller.signup
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primary,
                          foregroundColor: theme.colorScheme.onPrimary,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [Text(L10n.of(context).createAccount)],
                        ),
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

/// The line under the email field once the invited address is known: why the
/// field holds that address, or, while another address is typed, a warning
/// that never blocks Create account. Both keep their room whichever shows, so
/// the field does not move as the address is kept or changed.
class _InvitedEmailNote extends StatelessWidget {
  final String invitedEmail;
  final bool isInvited;
  final bool differs;
  final String otherEmailMessage;

  const _InvitedEmailNote({
    required this.invitedEmail,
    required this.isInvited,
    required this.differs,
    required this.otherEmailMessage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final warningStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.pangea.warning,
    );
    return Stack(
      children: [
        _KeptRoom(
          visible: isInvited,
          child: Text(
            l10n.invitedEmailFieldHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        _KeptRoom(
          visible: differs,
          // Announced as it appears, as the sign-up error is.
          child: Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6.0,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 16.0,
                  color: theme.pangea.warningGraphic,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.seatInviteOtherEmailTitle(invitedEmail),
                        style: warningStyle,
                      ),
                      Text(otherEmailMessage, style: warningStyle),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Shows [child] only while [visible], but keeps its room either way, and
/// hides it from screen readers while it is not shown.
class _KeptRoom extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _KeptRoom({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) => Visibility(
    visible: visible,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: child,
  );
}
