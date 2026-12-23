import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/avatar_provider.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_header.dart';
import 'package:fluffychat/routes/onboarding/onboarding_navigation_button_state.dart';
import 'package:fluffychat/routes/onboarding/onboarding_navigation_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_navigation_result.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page_group.dart';
import 'package:fluffychat/routes/onboarding/onboarding_resume.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_step_view.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_code_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/custom_course_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_cefr_level_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_language_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/profile_setup_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/user_type_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';
import 'package:fluffychat/widgets/matrix.dart';

class Onboarding extends StatefulWidget {
  const Onboarding({super.key});

  @override
  OnboardingController createState() => OnboardingController();
}

class OnboardingController extends State<Onboarding> {
  late OnboardingNavigationController _navigation;
  late final OnboardingStateController _state;

  late final ValueNotifier<OnboardingStep> _step;
  final ValueNotifier<bool> _loading = ValueNotifier(false);
  final ValueNotifier<Object?> _error = ValueNotifier(null);
  final ValueNotifier<OnboardingNavigationButtonState>
  _navigationButtonNotifier = ValueNotifier(
    OnboardingNavigationButtonState(enabled: false, target: null),
  );

  @override
  void initState() {
    super.initState();
    final client = Matrix.of(context).client;

    _state = OnboardingStateController(
      accountUpdater: UserAccountUpdater(),
      courseProvider: ClientCourseProvider(client: client),
      avatarProvider: RandomAvatarProvider(),
      trialInfoProvider: ClientTrialInfoProvider(
        client: client,
        inTrialWindow: MatrixState.pangeaController.userController
            .inTrialWindow(),
        subscriptionStatus: () => MatrixState
            .pangeaController
            .subscriptionController
            .subscriptionStatus,
        invitationWaiting: () => SpaceCodeRepo.seatInvitationWaiting,
      ),
      userType: client.selfIdentifiedRole,
    );

    final path = resumedOnboardingPath(client, _state);
    unawaited(
      client.saveOnboardingMark('started', client.markOnboardingStarted()),
    );

    _step = ValueNotifier(path.last);
    _openOn(path);
    _updateNavigationButton();
    _subscription.addListener(_reopenResumedRun);
  }

  final ValueListenable<SubscriptionState> _subscription =
      MatrixState.pangeaController.subscriptionController.state;

  /// Whether the person has moved off the page the run opened on.
  bool _moved = false;

  void _openOn(List<OnboardingStep> path) =>
      _navigation = OnboardingNavigationController(
        initialStep: path.last,
        previousSteps: path.sublist(0, path.length - 1),
      );

  /// A resumed run can open on its closing page, which is decided from the
  /// subscription status, and the status is often still loading then. Once
  /// it loads, a run the person has not moved in opens again on the page the
  /// status gives: the notice of given Pro, not the free-trial offer.
  void _reopenResumedRun() {
    if (!mounted || _moved || _loading.value) return;
    // Working out the path puts the saved level back into the run's state.
    // A level the person has just picked is kept, and the run stays on the
    // level page: only its Next saves the level, and it leads to the page
    // the status gives anyway.
    final pickedLevel = _state.languageLevel;
    final path = resumedOnboardingPath(_step.value.client, _state);
    if (pickedLevel != null && pickedLevel != _state.languageLevel) {
      _state.setLanguageLevel(pickedLevel);
      return;
    }
    if (path.last.runtimeType == _step.value.runtimeType) return;
    _openOn(path);
    _step.value = path.last;
    _updateNavigationButton();
  }

  NavigationResult _finishAtEnd(NavigationResult result) {
    if (result is ReachedEndNavigationResult) {
      unawaited(
        _navigation.step.client.saveOnboardingMark(
          'finished',
          _navigation.step.client.markOnboardingFinished(),
        ),
      );
    }
    return result;
  }

  @override
  void dispose() {
    _subscription.removeListener(_reopenResumedRun);
    _step.dispose();
    _loading.dispose();
    _error.dispose();
    _navigationButtonNotifier.dispose();
    super.dispose();
  }

  void _updateNavigationButton() =>
      _navigationButtonNotifier.value = OnboardingNavigationButtonState(
        enabled: _step.value.enableGoForward,
        target: _state.targetLanguage,
      );

  Future<void> _forward() async {
    GoogleAnalytics.completeTutorialStep(
      'onboarding',
      _navigation.currentStepIndex,
    );
    _moved = true;
    _loading.value = true;
    _dispatchNavigationResult(_finishAtEnd(await _navigation.forward()));
  }

  void _skip() {
    _moved = true;
    _dispatchNavigationResult(_finishAtEnd(_navigation.skip()));
  }

  void _back() {
    _moved = true;
    _dispatchNavigationResult(_navigation.back());
  }

  /// The page's name for a screen reader, from what the page is rather than
  /// where it sits in the run.
  String _stepLabel(OnboardingStep step) {
    final l10n = L10n.of(context);
    return switch (step) {
      ProfileSetupOnboardingStep() => l10n.editProfile,
      UserTypeOnboardingStep() => l10n.userRole,
      CourseCodeOnboardingStep() => l10n.joinWithClassCode,
      PickLanguageOnboardingStep() => l10n.languages,
      PickCefrLevelOnboardingStep() => l10n.level,
      CustomCourseOnboardingStep() => l10n.courseRequest,
      _ => l10n.onboarding,
    };
  }

  void _dispatchNavigationResult(NavigationResult result) {
    if (mounted) _error.value = null;

    switch (result) {
      case SuccessNavigationResult(step: final OnboardingStep step):
        // Drop the focus history before the swap, or the framework hands focus
        // to the last surviving control it remembers — the app bar's Back
        // button once it has been pressed — and the screen reader hears it
        // before the new step's body claims focus (#7582).
        FocusManager.instance.primaryFocus?.unfocus();
        _step.value = step;
      case ErrorNavigationResult(error: final Object error):
        _error.value = error;
      case ReachedBeginningNavigationResult():
      case ReachedEndNavigationResult():
        // world_v2: a joined course opens as a token-native `course` panel,
        // which needs the current workspace URI to build — the step only
        // exposes the space id ([joinedCourseSpaceId]); every other step
        // still returns a plain [stepDestination] path. See
        // routing.instructions.md.
        final spaceId = _step.value.joinedCourseSpaceId;
        context.go(
          spaceId != null
              ? WorkspaceNav.openCourseSection(
                  GoRouterState.of(context).uri,
                  spaceId,
                )
              : _step.value.stepDestination,
        );
    }

    if (mounted) {
      _updateNavigationButton();
      _loading.value = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _step,
      builder: (context, step, _) {
        final content = ListenableBuilder(
          listenable: Listenable.merge([_error, _loading]),
          builder: (context, _) {
            return OnboardingStepView(
              step: step,
              updateNavigationButton: _updateNavigationButton,
              error: _error.value,
              loading: _loading.value,
              hasNextStep: _navigation.hasNextStep,
              forward: _forward,
              skip: _skip,
            );
          },
        );

        if (step.customView) {
          return content;
        }

        // The whole step is one named, focusable group; a new step re-claims
        // focus for the screen reader (OnboardingPageGroup).
        return OnboardingPageGroup(
          stepKey: step,
          label: L10n.of(context).pageLabel(_stepLabel(step)),
          child: Scaffold(
            appBar: OnboardingHeader(
              hasPrevStep: _navigation.hasPrevStep,
              progress: _navigation.progress,
              step: _navigation.currentStepIndex,
              totalSteps: _navigation.totalSteps,
              onBack: _back,
            ),
            body: Column(
              children: [
                OnboardingAccountLine(client: step.client),
                Expanded(
                  child: Center(
                    // Cap the column at the step's width and pad the sides, so
                    // it never runs into the edges on a narrow window (the norm
                    // the rest of the app uses, e.g. `MaxWidthBody`).
                    // `width: infinity` makes the column fill up to the cap
                    // rather than shrink to its content.
                    child: Container(
                      width: double.infinity,
                      constraints: BoxConstraints(
                        maxWidth: step.contentMaxWidth,
                      ),
                      padding: const EdgeInsets.only(
                        left: 16.0,
                        right: 16.0,
                        bottom: 48.0,
                        top: 8.0,
                      ),
                      child: content,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
