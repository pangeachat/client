import 'package:flutter/material.dart';

import 'package:fluffychat/routes/settings/settings_audio/audio_settings_section.dart';
import 'package:fluffychat/routes/settings/settings_learning/learning_settings_view_model.dart';
import 'package:fluffychat/routes/settings/settings_learning/save_profile_settings.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Settings → Audio: every audio setting, on a page of its own rather than at
/// the end of Learning settings (#9791). The settings are part of the
/// learner's profile, so this page edits them through the same view model and
/// saves them the same way as Learning settings.
class SettingsAudio extends StatefulWidget {
  const SettingsAudio({super.key});

  @override
  State<SettingsAudio> createState() => _SettingsAudioState();
}

class _SettingsAudioState extends State<SettingsAudio> {
  late final LearningSettingsViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    _viewModel = LearningSettingsViewModel(
      MatrixState.pangeaController.userController.profile,
      onUpdateProfile: () =>
          saveProfileSettings(context, _viewModel, page: 'audio'),
    );
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MaxWidthBody(
        child: ListenableBuilder(
          listenable: _viewModel,
          builder: (context, _) => AudioSettingsSection(viewModel: _viewModel),
        ),
      ),
    );
  }
}
