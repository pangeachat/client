import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/listening_exposure_buffer.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';

/// What a read-aloud call is about to say, as constructs.
///
/// The listening lane already makes each caller name its category, because the
/// shared `TtsController.tryToSpeak` entry point is handed neither a room nor
/// an event and cannot derive one. The lemmas are the same kind of fact and
/// arrive the same way: only the caller knows which tokens its utterance
/// covers, so only the caller can declare them.
///
/// **Declaring is required, and [exempt] is how a path opts out.** Optional
/// instrumentation makes forgetting it the default — a new read-aloud path
/// would compile, analyze clean, pass every behavioural test and silently
/// record no exposure. A required parameter turns that omission into a compile
/// error, and a named exemption turns "this path speaks no L2 lemma" into
/// something a reader can check rather than infer from an absence.
///
/// See message-read-aloud.instructions.md (Word-level exposure).
class ListeningExposureDeclaration {
  /// The constructs this utterance covers, and the language it is spoken in.
  ///
  /// [langCode] is required and is not a formality. A stored use carries no
  /// language of its own, so one filed under the wrong language is
  /// indistinguishable from a real one afterwards — and the wrong language is
  /// what you get by default, because the drain files under whatever L2 the
  /// learner currently has set. Read-aloud is L2-gated, but voice messages and
  /// word taps inside a message are not: a multilingual room speaks whatever
  /// was written. So the language travels from whatever knows what was actually
  /// spoken. See analytics-system.instructions.md (Per-Language Isolation).
  const ListeningExposureDeclaration(
    this.constructs, {
    required String langCode,
  }) : _langCode = langCode,
       exemptReason = null,
       _onHeard = null;

  /// This path speaks nothing that should count as exposure to a lemma.
  ///
  /// [reason] is not read at runtime; it exists so the next reader can tell a
  /// deliberate exemption from an oversight.
  const ListeningExposureDeclaration.exempt(String reason)
    : constructs = const <ConstructIdentifier>[],
      _langCode = '',
      exemptReason = reason,
      _onHeard = null;

  /// This path speaks lemmas its caller cannot name yet: a message whose
  /// tokens arrive after its text (#10357).
  ///
  /// [onHeard] runs where the exposure would have been recorded, so only for
  /// an utterance that played to its end. The caller records the lemmas itself
  /// once it knows them.
  const ListeningExposureDeclaration.deferred({
    required String langCode,
    required void Function() onHeard,
  }) : constructs = const <ConstructIdentifier>[],
       _langCode = langCode,
       exemptReason = null,
       _onHeard = onHeard;

  /// The vocab constructs of [tokens] that are worth saving.
  ///
  /// `saveVocab` is the same gate every other lemma-level signal applies, so a
  /// token the rest of analytics ignores does not become visible only because
  /// it was read aloud.
  factory ListeningExposureDeclaration.ofTokens(
    Iterable<PangeaToken> tokens, {
    required String langCode,
  }) => ListeningExposureDeclaration([
    for (final token in tokens)
      if (token.lemma.saveVocab) token.vocabConstructID,
  ], langCode: langCode);

  final List<ConstructIdentifier> constructs;
  final String? exemptReason;
  final void Function()? _onHeard;

  /// The language of what is being spoken. Empty only for an exemption, which
  /// records nothing and so has no language to be wrong about.
  final String _langCode;

  /// The language this declaration records under, for callers that need to
  /// check it against the language actually handed to the player.
  String get langCode => _langCode;

  /// Records one exposure per declared construct against [userId]'s buffer.
  ///
  /// Synchronous and allocation-only: this runs on the playback path. Called
  /// only when a route actually played, so an utterance that resolved having
  /// spoken nothing records nothing.
  void record(String? userId) {
    _onHeard?.call();
    if (constructs.isEmpty) return;
    ListeningExposureBuffer.forAccount(
      userId ?? "",
    )?.record(constructs, langCode: _langCode);
  }
}
