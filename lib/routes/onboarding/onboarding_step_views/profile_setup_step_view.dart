import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/preset_avatar_picker.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_forward_button.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_step_body.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/profile_setup_onboarding_step.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

class ProfileSetupStepView extends StatefulWidget {
  final ProfileSetupOnboardingStep step;
  final bool loading;
  final Object? error;
  final bool hasNextStep;
  final VoidCallback forward;

  const ProfileSetupStepView({
    super.key,
    required this.step,
    required this.loading,
    required this.error,
    required this.hasNextStep,
    required this.forward,
  });

  @override
  ProfileSetupStepViewState createState() => ProfileSetupStepViewState();
}

class ProfileSetupStepViewState extends State<ProfileSetupStepView> {
  late final ProfileSetupOnboardingStep _step;

  final TextEditingController _displayNameController = TextEditingController();
  final TextEditingController _aboutController = TextEditingController();

  final ValueNotifier<AvatarInfo> _avatarNotifier = ValueNotifier(AvatarInfo());

  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _step = widget.step;
    _displayNameController.addListener(_setDisplayName);
    _aboutController.text = _step.state.about ?? _step.savedAbout;
    _setDefaultProfileInfo();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _displayNameController.removeListener(_setDisplayName);
    _displayNameController.dispose();
    _aboutController.dispose();
    _avatarNotifier.dispose();
    super.dispose();
  }

  void _setDisplayName() {
    _debounce?.cancel();
    _debounce = Timer(Duration(milliseconds: 300), () {
      _step.setDisplayName(_displayNameController.text);
      _debounce?.cancel();
      _debounce = null;
    });
  }

  void _setAvatarUrl(Uri url) {
    _step.setAvatarUrl(url);
    _avatarNotifier.value = AvatarInfo(avatarUrl: url);
  }

  void _setAvatarBytes(Uint8List bytes) {
    _step.setAvatarBytes(bytes);
    _avatarNotifier.value = AvatarInfo(avatarBytes: bytes);
  }

  Future<void> _setDefaultProfileInfo() async {
    final client = Matrix.of(context).client;
    final userID = client.userID!;
    final profile = await client.fetchOwnProfile();
    // Left before the profile loaded. The step saves its own defaults.
    if (!mounted) return;

    // A random preset only for an account with no avatar yet: onboarding
    // restarted before the learning language was saved keeps the saved one.
    final avatarInfo = _step.state.avatarInfo;
    final avatarBytes = avatarInfo?.avatarBytes;
    final avatarUrl =
        avatarInfo?.avatarUrl ??
        profile.avatarUrl ??
        _step.state.avatarProvider.getRandomAvatarUrl();

    if (avatarBytes != null) {
      _setAvatarBytes(avatarBytes);
    } else {
      _setAvatarUrl(avatarUrl);
    }

    final displayName =
        _step.state.displayName ??
        profile.displayName ??
        userID.localpart ??
        userID;

    _step.setDisplayName(displayName);
    _displayNameController.text = displayName;
  }

  Future<void> _uploadAvatarImage() async {
    final picked = await selectFiles(
      context,
      allowMultiple: false,
      type: FileType.image,
      // Above 0, iOS hands back JPEG instead of a HEIC camera photo (#9675).
      compressionQuality: 50,
    );

    await showFutureLoadingDialog(
      context: context,
      future: () async {
        final pickedFile = picked.firstOrNull;
        if (pickedFile == null) return;
        final bytes = await pickedFile.readAsBytes();

        final mimeType = lookupMimeType(pickedFile.name, headerBytes: bytes);

        if (!AppConfig.allowedMimeTypes.contains(mimeType)) {
          throw L10n.of(context).invalidInput;
        }

        _setAvatarBytes(bytes);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      spacing: 32.0,
      children: [
        Expanded(
          child: Center(
            child: OnboardingStepBody(
              label: L10n.of(context).profile,
              scrollable: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // `explicitChildNodes` keeps the texts under the photo
                  // button as their own nodes, read after it, rather than
                  // folded into this label ahead of it.
                  Semantics(
                    label: L10n.of(context).changeYourAvatar,
                    container: true,
                    explicitChildNodes: true,
                    child: ValueListenableBuilder(
                      valueListenable: _avatarNotifier,
                      builder: (context, _, _) {
                        final avatarInfo = _step.state.avatarInfo;
                        final avatarBytes = avatarInfo?.avatarBytes;
                        final avatarUrl = avatarInfo?.avatarUrl;

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(100.0),
                              child: ExcludeSemantics(
                                child: Container(
                                  width: 100.0,
                                  height: 100.0,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(100.0),
                                    color: theme.disabledColor,
                                  ),
                                  child: avatarUrl != null
                                      ? ImageByUrl(
                                          width: 100.0,
                                          imageUrl: avatarUrl,
                                        )
                                      : avatarBytes != null
                                      ? Image.memory(
                                          avatarBytes,
                                          fit: BoxFit.cover,
                                          semanticLabel: L10n.of(
                                            context,
                                          ).avatarPreview,
                                        )
                                      : SizedBox(),
                                ),
                              ),
                            ),
                            SizedBox(height: 16.0),
                            FilledButton.tonalIcon(
                              onPressed: _uploadAvatarImage,
                              icon: Icon(Icons.add_a_photo_outlined),
                              label: Text(L10n.of(context).addYourPhoto),
                            ),
                            SizedBox(height: 16.0),
                            Text(
                              L10n.of(context).orPickAnAvatar,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            SizedBox(height: 8.0),
                            PresetAvatarRow(onSelected: _setAvatarUrl),
                            SizedBox(height: 12.0),
                            Text(
                              L10n.of(context).safeProfilePhotoTip,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  SizedBox(height: 12.0),
                  ExcludeSemantics(
                    child: Text(
                      L10n.of(context).displayName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  SizedBox(height: 8.0),
                  Semantics(
                    label: L10n.of(context).displayName,
                    container: true,
                    child: ValueListenableBuilder(
                      valueListenable: _displayNameController,
                      builder: (context, text, _) => TextField(
                        controller: _displayNameController,
                        maxLength: 50,
                      ),
                    ),
                  ),
                  SizedBox(height: 12.0),
                  ExcludeSemantics(
                    child: Text(
                      L10n.of(context).aboutMeHint,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  SizedBox(height: 8.0),
                  Semantics(
                    label: L10n.of(context).aboutMeHint,
                    container: true,
                    child: TextField(
                      controller: _aboutController,
                      // Typing only: a tap that moves the cursor is no edit,
                      // so it cannot write this page's copy of the bio over
                      // one saved since.
                      onChanged: _step.setAbout,
                      decoration: InputDecoration(
                        hintText: L10n.of(context).aboutMeSuggestion,
                      ),
                      minLines: 1,
                      maxLines: 3,
                      maxLength: UserConstants.aboutMaxLength,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        OnboardingForwardButton(
          onPressed: _step.enableGoForward ? widget.forward : null,
          loading: widget.loading,
          error: widget.error,
          label: widget.hasNextStep
              ? _step.nextStepText(L10n.of(context))
              : _step.lastStepText(L10n.of(context)),
        ),
      ],
    );
  }
}
