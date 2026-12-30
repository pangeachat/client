import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/onboarding/teacher_language_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that asks a teacher let into the app with no L2
/// for one, over the app ([TeacherLanguageDialog]): set-up lets a teacher in
/// without one when its courses don't give it (PAuthGaurd.entersApp). The
/// workspace shell mounts it, so it never runs during onboarding.
class TeacherLanguagePrompt extends StatefulWidget {
  /// Takes the teacher's answers; the app's own [TaughtCourseAnswers] unless
  /// a test passes its own.
  final TaughtCourseAnswers Function(Client client)? taughtCourseAnswers;

  const TeacherLanguagePrompt({super.key, this.taughtCourseAnswers});

  @override
  State<TeacherLanguagePrompt> createState() => _TeacherLanguagePromptState();
}

class _TeacherLanguagePromptState extends State<TeacherLanguagePrompt> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAsk());
  }

  Future<void> _maybeAsk() async {
    // Waits for the profile and first sync, so the L2 read below is the
    // account's own.
    await TutorialSeenBackfill.instance.ensureResolved();
    if (!mounted) return;

    final client = Matrix.of(context).client;
    // Asks only an account that set-up let in as a teacher, the one way into
    // the app with no L2. Any other account here has an L2 in the profile the
    // route guards read, though its saved settings may not show it yet: an
    // account in the old profile format is moved to the new one without
    // waiting, and this would ask a returning learner what they teach.
    if (!client.teacherSetUpHere) return;
    if (client.savedUserSettings?.targetLanguage != null) return;

    final answers =
        widget.taughtCourseAnswers?.call(client) ??
        TaughtCourseAnswers(
          client: client,
          courseProvider: ClientCourseProvider(client: client),
          accountUpdater: UserAccountUpdater(),
        );
    // Asks again when something other than an answer closed it, such as the
    // browser's Back on the web replacing the page under it: the app needs a
    // language.
    var answered = false;
    while (!answered &&
        mounted &&
        client.isLogged() &&
        client.savedUserSettings?.targetLanguage == null) {
      answered =
          await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) =>
                TeacherLanguageDialog(client: client, answers: answers),
          ) ??
          false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
