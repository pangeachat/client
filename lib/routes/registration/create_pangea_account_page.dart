import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/authentication/p_logout.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Sets up an account before the app: saves its creation date, then sends it
/// to onboarding, or sets up a teacher, who skips onboarding
/// (OnboardingClientExtension.skipsOnboardingAsTeacher), and lets it into the
/// app.
class CreatePangeaAccountPage extends StatefulWidget {
  /// Takes a teacher's answers from the courses it teaches; the app's own
  /// [TaughtCourseAnswers] unless a test passes its own.
  final TaughtCourseAnswers Function(Client client)? taughtCourseAnswers;

  const CreatePangeaAccountPage({super.key, this.taughtCourseAnswers});

  @override
  CreatePangeaAccountPageState createState() => CreatePangeaAccountPageState();
}

class CreatePangeaAccountPageState extends State<CreatePangeaAccountPage> {
  bool _loading = true;
  Object? _profileError;

  static const Duration _saveTimeout = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    _setUp();
  }

  Future<void> _setUp() async {
    // Read now: the page can close before the setup below is done.
    final client = Matrix.of(context).client;
    final userController = MatrixState.pangeaController.userController;
    final teacher = client.skipsOnboardingAsTeacher;
    try {
      if (userController.createdAt != null && !teacher) {
        context.go('/onboarding');
        return;
      }

      setState(() {
        _loading = true;
        _profileError = null;
      });

      if (userController.createdAt == null) {
        await userController
            .updateProfile((profile) {
              return profile.copyWith(
                userSettings: profile.userSettings.copyWith(
                  // The saved profile is read before this runs, and may have
                  // a date this page could not see (#10068).
                  createdAt: profile.userSettings.createdAt ?? DateTime.now(),
                ),
              );
            }, waitForDataInSync: true)
            .timeout(_saveTimeout);

        await MatrixState.pangeaController.subscriptionController.reinitialize(
          client.userID,
        );
      }

      if (!teacher) {
        if (mounted) context.go('/onboarding');
        return;
      }

      final answers =
          widget.taughtCourseAnswers?.call(client) ??
          TaughtCourseAnswers(
            client: client,
            courseProvider: ClientCourseProvider(client: client),
            accountUpdater: UserAccountUpdater(),
          );
      await answers.saveAll().timeout(_saveTimeout);
      client.markTeacherSetUpHere();
      if (mounted) context.go(PRoutes.world);
    } catch (err, s) {
      // silent-ok: set-up cut off by logging out has no account left to set
      // up, and logging out leaves this page (repos-and-error-handling
      // .instructions.md).
      if (!client.isLogged()) return;
      ErrorHandler.logError(e: err, s: s, data: {});
      if (err is MatrixException) {
        _profileError = err.errorMessage;
      } else {
        _profileError = err;
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            OnboardingAccountLine(client: Matrix.of(context).client),
            Expanded(
              child: Center(
                child: _loading
                    ? const CircularProgressIndicator.adaptive()
                    : _profileError != null
                    ? Column(
                        spacing: 8.0,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ErrorIndicator(
                            message: L10n.of(context).oopsSomethingWentWrong,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                            ),
                            child: Text(
                              L10n.of(context).accountSetupFailedHelp,
                              textAlign: TextAlign.center,
                            ),
                          ),
                          Row(
                            spacing: 8.0,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: _setUp,
                                child: Text(L10n.of(context).tryAgain),
                              ),
                              // Nothing is behind this page, and an account
                              // without an L2 is routed back here, so logging
                              // out is the only other way out.
                              TextButton(
                                onPressed: () => pLogoutAction(context),
                                child: Text(L10n.of(context).logout),
                              ),
                            ],
                          ),
                        ],
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
