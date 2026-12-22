import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_audio/read_aloud_voice_dialog.dart';
import 'package:fluffychat/routes/settings/settings_audio/voice_picker_dialog.dart';
import 'package:fluffychat/routes/settings/settings_learning/learning_settings_view_model.dart';
import 'package:fluffychat/routes/settings/settings_learning/p_settings_switch_list_tile.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The audio settings on the Audio settings page: the voice for the target
/// language, and the per-surface audio toggles (words, choices, Listen First,
/// Hear it first, on new message, on message click).
class AudioSettingsSection extends StatelessWidget {
  final LearningSettingsViewModel viewModel;

  const AudioSettingsSection({super.key, required this.viewModel});

  /// Message read-aloud only enables when the device offers a known-good voice
  /// for the selected target language. The gate is re-run at tap time because
  /// the page-open answer can be stale (#8282); when it now fails, the dialog
  /// points to where a qualifying voice can be found and the toggles fall back
  /// to their disabled state. See message-read-aloud.instructions.md.
  Future<bool> _onEnableReadAloud(BuildContext context) async {
    final language = viewModel.selectedTargetLanguage;
    if (language == null) return false;
    if (await viewModel.refreshKnownGoodVoice()) {
      return true;
    }
    if (context.mounted) {
      await showDialog(
        context: context,
        builder: (context) =>
            ReadAloudVoiceDialog(language: language.displayName),
      );
    }
    return false;
  }

  String _pickedVoiceName(BuildContext context, LanguageModel language) {
    final device = viewModel.pickedDeviceVoice;
    if (device != null) return device;
    final server = viewModel.pickedServerVoice;
    final isSubscribed = MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent;
    if (server != null && isSubscribed) {
      return language.displayVoiceName(server) ?? server;
    }
    return L10n.of(context).voiceAuto;
  }

  @override
  Widget build(BuildContext context) {
    // Without a known-good voice the message-audio settings cannot do
    // anything, so those toggles render disabled and a single note above them
    // carries the explanation plus the toolbar alternative (#8664). See
    // message-read-aloud.instructions.md.
    final hasVoice = viewModel.hasKnownGoodVoice;
    final language = viewModel.selectedTargetLanguage?.displayName;
    // Read from the PENDING profile, not the saved one, so turning choice
    // audio off releases Listen First in the same breath rather than after a
    // save.
    final hasChoiceAudio = viewModel.getToolSetting(ToolSetting.audioChoices);
    final targetLanguage = viewModel.selectedTargetLanguage;
    return Column(
      children: [
        if (targetLanguage != null)
          ListTile(
            leading: const Icon(Icons.record_voice_over_outlined),
            title: Text(L10n.of(context).voice),
            subtitle: Text(_pickedVoiceName(context, targetLanguage)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog(
              context: context,
              builder: (context) => VoicePickerDialog(
                viewModel: viewModel,
                language: targetLanguage,
              ),
            ),
          ),
        ...ToolSetting.audioSettings
            .where(
              (setting) =>
                  !setting.isMessageAudioSetting &&
                  !setting.requiresChoiceAudio,
            )
            .map(
              (setting) => ProfileSettingsSwitchListTile.adaptive(
                defaultValue: viewModel.getToolSetting(setting),
                title: setting.toolName(context),
                subtitle: setting.toolDescription(context),
                onChange: (v) => viewModel.updateToolSetting(setting, v),
              ),
            ),
        // Listen First sequences choice audio, so with that audio off it is
        // a mode that plays nothing. Offered as unavailable, with the reason,
        // rather than as a switch that flips and changes nothing.
        ...ToolSetting.audioSettings
            .where((s) => s.requiresChoiceAudio)
            .map(
              (setting) => SwitchListTile.adaptive(
                value: hasChoiceAudio && viewModel.getToolSetting(setting),
                title: Text(setting.toolName(context)),
                subtitle: Text(
                  hasChoiceAudio
                      ? setting.toolDescription(context)
                      : L10n.of(context).listenFirstNeedsChoiceAudio,
                ),
                activeThumbColor: Theme.of(context).pangea.successFixedDim,
                onChanged: !hasChoiceAudio
                    ? null
                    : (v) => viewModel.updateToolSetting(setting, v),
              ),
            ),
        if (!hasVoice && language != null)
          ListTile(
            subtitle: Text(L10n.of(context).readAloudNoVoiceNote(language)),
          ),
        ...ToolSetting.audioSettings
            .where((setting) => setting.isMessageAudioSetting)
            .map(
              (setting) => SwitchListTile.adaptive(
                value: viewModel.getToolSetting(setting),
                title: Text(setting.toolName(context)),
                subtitle: Text(setting.toolDescription(context)),
                activeThumbColor: Theme.of(context).pangea.successFixedDim,
                onChanged: !hasVoice
                    ? null
                    : (v) async {
                        if (v) {
                          final enabled = await _onEnableReadAloud(context);
                          // A learner who closed the page during the voice
                          // check took its view model with it.
                          if (!enabled || !context.mounted) return;
                        }
                        viewModel.updateToolSetting(setting, v);
                      },
              ),
            ),
      ],
    );
  }
}
