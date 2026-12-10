import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/authentication/p_logout.dart';
import 'package:fluffychat/features/user/account_email_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_header.dart';

/// The account being set up, and a way to sign out of it, at the top right of
/// every page before the app (onboarding.instructions.md): the teacher
/// dashboard can sign a browser in, so a person may not know which account
/// they are setting up. Shows the account's email address, or its username
/// until that loads or when it has none.
class OnboardingAccountLine extends StatefulWidget {
  final Client client;

  const OnboardingAccountLine({super.key, required this.client});

  /// Room for the button's tap target, so a bar can reserve the line's height.
  static const double height = 48.0;

  @override
  State<OnboardingAccountLine> createState() => _OnboardingAccountLineState();
}

class _OnboardingAccountLineState extends State<OnboardingAccountLine> {
  /// Each account's address once read, so the line on every later page shows
  /// it at once instead of the username first.
  static final Expando<String> _knownEmails = Expando();

  late final ValueNotifier<String?> _email = ValueNotifier(
    _knownEmails[widget.client],
  );

  @override
  void initState() {
    super.initState();
    if (_email.value == null) _loadEmail();
  }

  Future<void> _loadEmail() async {
    final String? email;
    try {
      email = await widget.client.accountEmail;
    } catch (_) {
      // silent-ok: the username already shown names the account too; the
      // address only reads more familiar, and its server may be out of reach.
      return;
    }
    if (email == null) return;
    _knownEmails[widget.client] = email;
    if (mounted) _email.value = email;
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final username = widget.client.userID?.localpart ?? '';

    return SizedBox(
      height: OnboardingAccountLine.height,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: OnboardingHeader.maxWidth,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: ValueListenableBuilder(
                    valueListenable: _email,
                    builder: (context, email, _) => Text(
                      l10n.signedInAs(email ?? username),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => pLogoutAction(context),
                  child: Text(l10n.notYou),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
