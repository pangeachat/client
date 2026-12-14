import 'package:flutter/material.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_models.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_repo.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Fetches and exposes the v2 [PTResponse] for a given surface text.
///
/// Exposes both the [PTRequest] used and the full [PTResponse] received,
/// which callers need for token feedback and disambiguation.
class PhoneticTranscriptionBuilder extends StatefulWidget {
  final LanguageModel textLanguage;
  final String text;
  final ValueNotifier<int>? reloadNotifier;

  /// False where the transcription must not be fetched, as in an offline
  /// practice session: the builder then stays idle.
  final bool enabled;

  final Widget Function(
    BuildContext context,
    PhoneticTranscriptionBuilderState controller,
  )
  builder;

  const PhoneticTranscriptionBuilder({
    super.key,
    required this.textLanguage,
    required this.text,
    required this.builder,
    this.reloadNotifier,
    this.enabled = true,
  });

  @override
  PhoneticTranscriptionBuilderState createState() =>
      PhoneticTranscriptionBuilderState();
}

class PhoneticTranscriptionBuilderState
    extends State<PhoneticTranscriptionBuilder> {
  final ValueNotifier<AsyncState<PTResponse>> _loader = ValueNotifier(
    const AsyncState.idle(),
  );

  @override
  void initState() {
    super.initState();
    _load();
    widget.reloadNotifier?.addListener(_load);
  }

  @override
  void didUpdateWidget(covariant PhoneticTranscriptionBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.textLanguage != widget.textLanguage) {
      _load();
    }
  }

  @override
  void dispose() {
    widget.reloadNotifier?.removeListener(_load);
    _loader.dispose();
    super.dispose();
  }

  AsyncState<PTResponse> get state => _loader.value;
  bool get isError => _loader.value is AsyncError;
  bool get isLoaded => _loader.value is AsyncLoaded;

  /// The full v2 response (for feedback and disambiguation).
  PTResponse? get ptResponse =>
      isLoaded ? (_loader.value as AsyncLoaded<PTResponse>).value : null;

  /// The request that was used to fetch this response.
  PTRequest get ptRequest => _request;

  /// Convenience: the first transcription string (for simple display).
  String? get transcription =>
      ptResponse?.pronunciations.firstOrNull?.transcription;

  PTRequest get _request => PTRequest(
    surface: widget.text,
    langCode: widget.textLanguage.langCode,
    userL1: MatrixState.pangeaController.userController.userL1Code ?? 'en',
    userL2: MatrixState.pangeaController.userController.userL2Code ?? 'en',
  );

  int _loadVersion = 0;

  Future<void> _load() async {
    if (!widget.enabled) return;
    final version = ++_loadVersion;
    _loader.value = const AsyncState.loading();
    final resp = await PTV2Repo.instance.get(_request);

    // A newer load started under this one (the text changed), so this result
    // is stale. Same guard as LemmaMeaningBuilder.
    if (!mounted || version != _loadVersion) return;
    resp.isError
        ? _loader.value = AsyncState.error(resp.asError!.error)
        : _loader.value = AsyncState.loaded(resp.asValue!.value);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _loader,
      builder: (context, _, _) => widget.builder(context, this),
    );
  }
}
