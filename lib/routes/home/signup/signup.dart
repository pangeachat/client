import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/authentication/email_address_policy.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/features/user/own_profile_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/routes/home/signup/request_token_client_extension.dart';
import 'package:fluffychat/routes/home/signup/signup_failure.dart';
import 'package:fluffychat/routes/home/signup/signup_view.dart';
import 'package:fluffychat/routes/home/signup/signup_with_email_view.dart';
import 'package:fluffychat/routes/home/store_login_method_repo.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class SignupPage extends StatefulWidget {
  final bool withEmail;
  final StudentInvitationApi? invitationApi;

  const SignupPage({this.withEmail = false, this.invitationApi, super.key});

  @override
  SignupPageController createState() => SignupPageController();
}

class SignupPageController extends State<SignupPage> {
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController emailController = TextEditingController();

  String? usernameText;
  String? passwordText;
  String? emailText;

  bool loadingSignup = false;
  bool showPassword = false;
  bool noEmailWarningConfirmed = false;
  bool displaySecondPasswordField = false;

  PreviousLoginInfo? prevInfo;

  /// The invitation the visitor arrived with, and the address it names.
  PendingInvitation? _invitation;
  String? _invitedEmail;
  (bool, bool) _emailNote = (false, false);

  @override
  void initState() {
    super.initState();

    usernameController.addListener(() {
      _setStateOnTextChange(usernameText, usernameController.text);
      usernameText = usernameController.text;
    });

    passwordController.addListener(() {
      _setStateOnTextChange(passwordText, passwordController.text);
      passwordText = passwordController.text;
    });

    emailController.addListener(() {
      _setStateOnTextChange(emailText, emailController.text);
      emailText = emailController.text;
      _updateEmailNote();
    });

    _setPreviousLoginMethod();
    if (widget.withEmail) _fillInvitedEmail();
  }

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    emailController.dispose();
    loadingSignup = false;
    super.dispose();
  }

  void setSignupError(String? error) {
    signupError = error;
    if (mounted) setState(() {});
  }

  bool get enableSignUp =>
      !loadingSignup &&
      emailController.text.isNotEmpty &&
      usernameController.text.isNotEmpty &&
      passwordController.text.isNotEmpty;

  void _setStateOnTextChange(String? oldText, String newText) {
    if ((oldText == null || oldText.isEmpty) && (newText.isNotEmpty)) {
      setState(() {});
    }
    if ((oldText != null && oldText.isNotEmpty) && (newText.isEmpty)) {
      setState(() {});
    }
  }

  static const int minPassLength = 6;

  void toggleShowPassword() => setState(() => showPassword = !showPassword);

  // String? get domain => VRouter.of(context).queryParameters['domain'];

  final GlobalKey<FormState> formKey = GlobalKey<FormState>();

  void onPasswordType(String text) {
    if (text.length >= minPassLength && !displaySecondPasswordField) {
      setState(() {
        displaySecondPasswordField = true;
      });
    }
  }

  String? password1TextFieldValidator(String? value) {
    if (value!.isEmpty) {
      return L10n.of(context).chooseAStrongPassword;
    }
    if (value.length < minPassLength) {
      return L10n.of(
        context,
      ).pleaseChooseAtLeastChars(minPassLength.toString());
    }
    return null;
  }

  String? password2TextFieldValidator(String? value) {
    if (value!.isEmpty) {
      return L10n.of(context).repeatPassword;
    }
    if (value != passwordController.text) {
      return L10n.of(context).passwordsDoNotMatch;
    }
    return null;
  }

  String? emailTextFieldValidator(String? value) {
    if (value == null || value.isEmpty) {
      return L10n.of(context).pleaseEnterEmail;
    }
    if (!EmailAddressPolicy.isValid(value)) {
      return L10n.of(context).pleaseEnterValidEmail;
    }
    return null;
  }

  String? signupError;

  void signup([dynamic _]) async {
    setSignupError(null);
    final valid = formKey.currentState!.validate();
    if (!valid) return;
    if (!await _confirmEmail() || !mounted) return;
    setState(() => loadingSignup = true);

    final resp = await showFutureLoadingDialog(
      context: context,
      future: _signupFuture,
    );

    if (!mounted) return;
    setState(() => loadingSignup = false);

    // An unexpected failure was reported and shown by the dialog itself.
    if (resp.isError) return;

    final failure = resp.asValue?.value;
    if (failure == null) {
      context.go('/registration');
      return;
    }
    setSignupError(failure.localizedMessage(context));
  }

  /// Null on success. An expected outcome — a taken username, a rate limit, a
  /// cancelled request — comes back as a value so it stays off the error path
  /// and out of Sentry (#8370); anything else propagates and is reported.
  Future<SignupFailure?> _signupFuture() async {
    try {
      await _register();
      return null;
    } catch (e) {
      final failure = SignupFailure.from(e);
      if (failure == null) rethrow;
      return failure;
    }
  }

  Future<void> _register() async {
    await LoginMethodRepo.clearStoredLoginMethod();

    final client = await Matrix.of(context).getLoginClient();
    final email = emailController.text;

    final displayname = usernameController.text;
    final localPart = displayname.toLowerCase().replaceAll(' ', '_');

    if (email.isNotEmpty) {
      Matrix.of(context).currentClientSecret = DateTime.now()
          .millisecondsSinceEpoch
          .toString();

      Matrix.of(context).currentRegistrationEmail = email;
      Matrix.of(context).currentRegisrationUsername = localPart;
      Matrix.of(context).currentSendAttempt = 0;
      Matrix.of(context).currentThreepidCreds = await client
          .requestTokenToRegister(
            Matrix.of(context).currentClientSecret,
            email,
            localPart,
            0,
          );
    }

    GoogleAnalytics.prepareLogin("pangea");
    try {
      await client.uiaRequestBackground<RegisterResponse?>(
        (auth) => client.register(
          username: localPart,
          password: passwordController.text,
          initialDeviceDisplayName: PlatformInfos.clientName,
          auth: auth,
        ),
      );
    } catch (_) {
      GoogleAnalytics.cancelPendingLogin();
      rethrow;
    }

    if (!client.isLogged()) {
      GoogleAnalytics.cancelPendingLogin();
      throw Exception(L10n.of(context).oopsSomethingWentWrong);
    }

    await LoginMethodRepo.storeLoginMethod(
      userID: client.userID!,
      method: LoginMethod.email,
    );
    GoogleAnalytics.signUp("pangea");

    if (displayname != localPart && client.userID != null) {
      await saveSignupDisplayName(client, displayname);
    }
  }

  Future<void> _setPreviousLoginMethod() async {
    final loginMethod = await LoginMethodRepo.getStoredLoginMethod();
    if (!mounted) return;
    if (loginMethod != null) {
      setState(() => prevInfo = loginMethod);
    }
  }

  void onInvitationDropped() => setState(() {});

  Future<void> _fillInvitedEmail() async {
    final invitation = _invitation = SpaceCodeRepo.arrivedInvitation;
    if (invitation == null) return;
    final api = widget.invitationApi ?? StudentInvitationApi.signedOut();
    final String? invitedEmail;
    try {
      invitedEmail = (await api.hint(invitation)).invitedEmail;
      // silent-ok: the look-up reported it; they can type the address.
    } catch (_) {
      return;
    }
    if (!mounted) return;
    _invitedEmail = invitedEmail;
    if (emailController.text.isEmpty) emailController.text = invitedEmail ?? '';
    // An address typed before the answer is judged now, not at the next key.
    _updateEmailNote();
  }

  /// The line under the email field says why the invited address is there,
  /// or warns that another address is typed, so it changes as the address is
  /// kept or changed.
  void _updateEmailNote() {
    final note = (emailIsInvited, emailDiffersFromInvited);
    if (note != _emailNote) setState(() => _emailNote = note);
  }

  /// The address the invitation was sent to, once its hint has named it, for
  /// as long as the device still holds that invitation. The stored invitation
  /// expires only when it is read (SpaceCodeRepo.cacheTTL), and a link opened
  /// since replaces it, so the form reads it again rather than trusting the one
  /// it opened with.
  String? get invitedEmail =>
      SpaceCodeRepo.arrivedInvitation?.encode() == _invitation?.encode()
      ? _invitedEmail
      : null;

  /// Whether the email field holds the address the invitation was sent to,
  /// so the form can say why it is filled in.
  bool get emailIsInvited {
    final invited = invitedEmail;
    return invited != null &&
        emailController.text.trim().toLowerCase() == invited.toLowerCase();
  }

  /// Whether the email field holds an address other than the invited one.
  /// The form then warns under the field without blocking: a teacher's claim
  /// link still claims the course with any address, and a student still
  /// joins, with the seat waiting for the teacher (#10105).
  bool get emailDiffersFromInvited =>
      invitedEmail != null &&
      emailController.text.trim().isNotEmpty &&
      !emailIsInvited;

  /// What signing up with another address than the invited one leads to, said
  /// under the email field and asked when they tap Create account: a
  /// student's teacher approves the address, and a teacher still gets the
  /// course.
  String otherEmailMessage(L10n l10n) => _invitation?.claimCode == null
      ? l10n.seatInviteOtherEmailApprovalMessage
      : l10n.courseInviteOtherEmailMessage;

  /// Whether to go on signing up: asks first when the typed address is not the
  /// invited one, and puts the invited one back when that is picked.
  /// Closing the question without an answer signs up with neither.
  Future<bool> _confirmEmail() async {
    final invitedEmail = this.invitedEmail;
    if (invitedEmail == null ||
        emailController.text.trim().toLowerCase() ==
            invitedEmail.toLowerCase()) {
      return true;
    }
    final l10n = L10n.of(context);
    final result = await showOkCancelAlertDialog(
      context: context,
      title: l10n.seatInviteOtherEmailTitle(invitedEmail),
      message: otherEmailMessage(l10n),
      okLabel: l10n.seatInviteUseInvitedEmail(invitedEmail),
      cancelLabel: l10n.seatInviteContinueAnyway,
      // There is no Cancel: tapping outside is the way back to the form, and
      // iOS dialogs ignore it unless told otherwise.
      barrierDismissible: true,
    );
    if (result == OkCancelResult.ok) emailController.text = invitedEmail;
    return result != null;
  }

  @override
  Widget build(BuildContext context) =>
      widget.withEmail ? SignupWithEmailView(this) : SignupPageView(this);
}

/// Saves the name typed at sign-up as the new account's first display name.
/// The account already exists, so a name the server's name checks refuse must
/// not fail sign-up: the account keeps its username as its name, and the
/// onboarding profile page that follows starts from that username, where the
/// person can choose another (a refused one is explained there). Any other
/// failure propagates as before.
@visibleForTesting
Future<void> saveSignupDisplayName(Client client, String displayName) async {
  try {
    await client.setOwnDisplayName(displayName);
  } catch (e) {
    if (ModerationRefusal.fromError(e) == null) rethrow;
    // silent-ok: the server refused the name; the username stays the name,
    // and the onboarding profile page, next, lets the person choose another.
  }
}
