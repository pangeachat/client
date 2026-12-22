import 'package:flutter/material.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/settings/settings_learning/learning_settings_view_model.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The voices the learner can pick for their target language (#10025): Auto,
/// this device's voices, and for Pro learners the server's voices, each with
/// a sample. The pick saves as soon as it is made.
class VoicePickerDialog extends StatefulWidget {
  final LearningSettingsViewModel viewModel;
  final LanguageModel language;

  const VoicePickerDialog({
    super.key,
    required this.viewModel,
    required this.language,
  });

  @override
  State<VoicePickerDialog> createState() => _VoicePickerDialogState();
}

class _VoicePickerDialogState extends State<VoicePickerDialog> {
  static const _auto = 'auto';
  static const _devicePrefix = 'device:';
  static const _serverPrefix = 'server:';

  List<Map<String, String>>? _deviceVoices;

  @override
  void initState() {
    super.initState();
    _loadDeviceVoices();
  }

  Future<void> _loadDeviceVoices() async {
    final voices = await TtsController.deviceVoicesFor(
      widget.language.langCode,
    );
    if (mounted) setState(() => _deviceVoices = voices);
  }

  bool get _showServerVoices => MatrixState
      .pangeaController
      .subscriptionController
      .showSubscriptionGatedContent;

  String get _selected {
    final device = widget.viewModel.pickedDeviceVoice;
    if (device != null) return '$_devicePrefix$device';
    final server = widget.viewModel.pickedServerVoice;
    if (server != null && _showServerVoices) return '$_serverPrefix$server';
    return _auto;
  }

  Future<void> _onPicked(String? value) async {
    if (value == null) return;
    await widget.viewModel.pickVoice(
      deviceVoice: value.startsWith(_devicePrefix)
          ? value.substring(_devicePrefix.length)
          : null,
      serverVoice: value.startsWith(_serverPrefix)
          ? value.substring(_serverPrefix.length)
          : null,
    );
    if (mounted) setState(() {});
  }

  /// The sample is spoken in the target language, so it is read from that
  /// language's strings, and from the learner's own where the app has none.
  Future<String> _sampleText() async {
    final base = widget.language.langCode.split('-').first;
    final supported = L10n.supportedLocales.any((l) => l.languageCode == base);
    // Numbers are read in the voice's own language, so they make a sample
    // of any language the app has no strings for.
    return supported
        ? (await lookupL10n(Locale(base))).voiceSample
        : '1, 2, 3, 4, 5';
  }

  Widget _sampleButton(
    BuildContext context, {
    String? deviceVoice,
    String? serverVoice,
  }) {
    return IconButton(
      icon: const Icon(Icons.play_arrow_outlined),
      tooltip: L10n.of(context).playVoiceSample,
      onPressed: () async {
        final text = await _sampleText();
        if (!mounted) return;
        await TtsController.playVoiceSample(
          text,
          langCode: widget.language.langCode,
          deviceVoice: deviceVoice,
          serverVoice: serverVoice,
        );
      },
    );
  }

  @override
  void dispose() {
    TtsController.stopVoiceSample();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final deviceVoices = _deviceVoices;
    return AlertDialog(
      title: Text(l10n.voice),
      contentPadding: const EdgeInsets.symmetric(vertical: 16.0),
      content: SizedBox(
        width: 400,
        child: RadioGroup<String>(
          groupValue: _selected,
          onChanged: _onPicked,
          child: ListView(
            shrinkWrap: true,
            children: [
              RadioListTile<String>(
                value: _auto,
                title: Text(l10n.voiceAuto),
                subtitle: Text(l10n.voiceAutoDescription),
              ),
              ListTile(
                title: Text(
                  l10n.deviceVoicesHeader,
                  style: theme.textTheme.titleSmall,
                ),
                subtitle: Text(l10n.deviceVoicesNote),
              ),
              if (deviceVoices == null)
                const Center(child: CircularProgressIndicator.adaptive())
              else if (deviceVoices.isEmpty)
                ListTile(
                  subtitle: Text(
                    l10n.noDeviceVoices(widget.language.displayName),
                  ),
                )
              else
                for (final voice in deviceVoices)
                  RadioListTile<String>(
                    value: '$_devicePrefix${voice['name']}',
                    title: Text(voice['name'] ?? ''),
                    subtitle: Text(voice['locale'] ?? ''),
                    secondary: _sampleButton(
                      context,
                      deviceVoice: voice['name'],
                    ),
                  ),
              if (_showServerVoices &&
                  widget.language.voiceOptions.isNotEmpty) ...[
                ListTile(
                  title: Text(
                    l10n.serverVoicesHeader,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final voice in widget.language.voiceOptions)
                  RadioListTile<String>(
                    value: '$_serverPrefix${voice.shortName}',
                    title: Text(voice.displayName),
                    secondary: _sampleButton(
                      context,
                      serverVoice: voice.shortName,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}
