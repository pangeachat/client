import 'dart:typed_data';

import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/features/user/own_profile_client_extension.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/user_type_onboarding_step.dart';

class ProfileSetupOnboardingStep extends OnboardingStep {
  ProfileSetupOnboardingStep({
    required super.client,
    required super.state,
    required super.maxRemainingSteps,
  });

  void setDisplayName(String name) => state.setDisplayName(name);

  void setAvatarBytes(Uint8List bytes) =>
      state.setAvatarInfo(AvatarInfo(avatarBytes: bytes));

  void setAvatarUrl(Uri url) => state.setAvatarInfo(AvatarInfo(avatarUrl: url));

  void setAbout(String about) => state.setAbout(about);

  /// The bio already saved to the account, so a run restarted on this page
  /// shows it.
  String get savedAbout =>
      Profile.fromAccountData(
        client.accountData[UserConstants.userProfile]?.content,
      )?.userSettings.about ??
      '';

  @override
  Future<OnboardingStep?> execute() async {
    Uri? avatarUrl = state.avatarInfo?.avatarUrl;
    final avatarBytes = state.avatarInfo?.avatarBytes;
    var saved = true;
    if (avatarBytes != null && avatarUrl == null) {
      try {
        avatarUrl = await client.uploadContent(avatarBytes);
        // Kept as the uploaded address, so moving forward again doesn't upload
        // the same picture a second time.
        state.setAvatarInfo(AvatarInfo(avatarUrl: avatarUrl));
      } catch (e, s) {
        saved = false;
        ErrorHandler.logError(e: e, s: s, data: {});
      }
    }

    final currentProfile = await client.fetchOwnProfile();

    // Next can come before the page has loaded the profile and picked an
    // avatar; an account with none still gets a random preset.
    if (avatarUrl == null &&
        avatarBytes == null &&
        currentProfile.avatarUrl == null) {
      avatarUrl = state.avatarProvider.getRandomAvatarUrl();
      state.setAvatarInfo(AvatarInfo(avatarUrl: avatarUrl));
    }

    try {
      if (avatarUrl != null && avatarUrl != currentProfile.avatarUrl) {
        await client.setOwnAvatarUrl(avatarUrl);
      }
    } catch (e, s) {
      saved = false;
      ErrorHandler.logError(e: e, s: s, data: {});
    }

    try {
      final displayName = state.displayName;
      if (displayName != null && displayName != currentProfile.displayName) {
        await client.setOwnDisplayName(displayName);
      }
    } catch (e, s) {
      // A name the server's name checks refused stops here: the page shows
      // why and stays until another name passes (onboarding.instructions.md).
      if (ModerationRefusal.fromError(e) != null) rethrow;
      saved = false;
      ErrorHandler.logError(e: e, s: s, data: {});
    }

    final about = state.about;
    try {
      if (about != null && about != savedAbout) {
        await state.accountUpdater.updateProfile(
          (profile) => profile.copyWith(
            userSettings: profile.userSettings.copyWith(about: about),
          ),
        );
      }
    } catch (e, s) {
      saved = false;
      ErrorHandler.logError(e: e, s: s, data: {});
    }

    // Awaited so that reaching the role page means a resumed run opens there
    // (onboarding.instructions.md § What onboarding reads and saves). Left
    // unmarked after a failed save, or if this write fails, the run resumes on
    // this page.
    if (saved) {
      try {
        await client.markOnboardingProfileSaved();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {'mark': 'profile_saved'});
      }
    }

    return UserTypeOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: 4,
    );
  }

  @override
  OnboardingStep? skip() => UserTypeOnboardingStep(
    client: client,
    state: state,
    maxRemainingSteps: 4,
  );
}
