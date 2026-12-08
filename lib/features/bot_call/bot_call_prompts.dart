/// What the app adds to the voice model's instructions for one reply of a
/// call with Pangea Bot. The scene's own instructions come from choreo with
/// the session; a reply's `instructions` replace them for that reply only, so
/// each of these is sent after them ([withScene]).
class BotCallPrompts {
  BotCallPrompts._();

  /// "Say that again, slower": the bot's last line, the same words.
  static String repeat(String line) =>
      'The learner asked you to say your last line again. Say only the words '
      'between the quotes below, slowly and clearly, with a short pause '
      'between phrases. Start immediately with their first word and stop '
      'after their last word: no introduction, no comment, nothing before or '
      'after them. "$line"';

  /// The last reply asked for when the call is nearly out of time.
  static const wrapUp =
      'The call ends in a few seconds. In one short line, close the scene '
      'naturally and say goodbye. Do not ask a question or start anything '
      'new.';

  /// A hint for the learner, written, never spoken. [language] is the
  /// language the learner practises; [level] their CEFR level, if known.
  static String hint({required String language, String? level}) =>
      'Do not speak to the learner. Write ONE short sentence in $language'
      '${level == null ? '' : ', at CEFR level $level'} that the learner '
      'could say next in this conversation to move toward a goal of the '
      'scene they have not reached yet. Write only that sentence: no quotes, '
      'no translation, no explanation.';

  /// [extra] after the scene's own instructions [scene], when known.
  static String withScene(String? scene, String extra) =>
      scene == null || scene.trim().isEmpty ? extra : '$scene\n\n$extra';
}
