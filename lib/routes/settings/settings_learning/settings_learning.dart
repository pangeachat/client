import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_learning/learning_settings_view_model.dart';
import 'package:fluffychat/routes/settings/settings_learning/save_profile_settings.dart';
import 'package:fluffychat/routes/settings/settings_learning/settings_learning_view.dart';
import 'package:fluffychat/widgets/matrix.dart';

class SettingsLearning extends StatefulWidget {
  const SettingsLearning({super.key});

  @override
  SettingsLearningController createState() => SettingsLearningController();
}

class SettingsLearningController extends State<SettingsLearning> {
  late final LearningSettingsViewModel viewModel;

  final ValueNotifier<String?> languageMatchError = ValueNotifier(null);
  final ScrollController scrollController = ScrollController();

  @override
  void initState() {
    super.initState();

    viewModel = LearningSettingsViewModel(
      MatrixState.pangeaController.userController.profile,
      onUpdateProfile: _updateProfile,
    );

    if (viewModel.hasIdenticalLanguages) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          languageMatchError.value = L10n.of(context).noIdenticalLanguages;
        }
      });
    }
  }

  @override
  void dispose() {
    scrollController.dispose();
    viewModel.dispose();
    languageMatchError.dispose();
    super.dispose();
  }

  Future<void> _updateProfile() async {
    if (viewModel.hasIdenticalLanguages) {
      languageMatchError.value = L10n.of(context).noIdenticalLanguages;
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      languageMatchError.value = null;
    }

    await saveProfileSettings(context, viewModel, page: 'learning');
  }

  @override
  Widget build(BuildContext context) => SettingsLearningView(this);
}
