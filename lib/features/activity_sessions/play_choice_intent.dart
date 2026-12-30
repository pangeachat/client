import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Who the learner chose to play with on the start page's first step.
enum PlayChoice {
  bot,
  others,

  /// "Start my own": with others, in a session of the learner's own.
  own;

  String label(L10n l10n) => switch (this) {
    bot => l10n.startChoiceWithBot,
    others || own => l10n.startChoiceWithOthers,
  };
}

/// The choices made so far in a start, shown under the page's title.
typedef StartChoices = ({PlayChoice choice, PlayLevel? level, String? role});

/// Remembers the play choice across the hop from the start page to the role
/// picker and back, so the role step can say what was chosen and its back
/// arrow can return to the level step of the same choice (#10149). In memory
/// only, like `PlayLevelIntent`: every start sets it again.
class PlayChoiceIntent {
  static final Map<String, PlayChoice> _choices = {};
  static final Map<String, Uri> _launchedFrom = {};
  static String? _resume;

  static void set(String activityId, PlayChoice choice) =>
      _choices[activityId] = choice;

  static PlayChoice? peek(String activityId) => _choices[activityId];

  /// Ask the start page of [activityId] to reopen the level step when it next
  /// shows: the role step's back arrow.
  static void resumeLevelStep(String activityId) => _resume = activityId;

  /// The choice whose level step [activityId]'s start page should reopen, once.
  static PlayChoice? takeResume(String activityId) {
    if (_resume != activityId) return null;
    _resume = null;
    return _choices[activityId];
  }

  /// Where [activityId]'s start page was when its role step opened, so back
  /// returns to exactly that page: a launch can scope the location to a
  /// course the page was not opened in.
  static void launchedFrom(String activityId, Uri location) =>
      _launchedFrom[activityId] = location;

  /// Where the role step of [activityId] goes back to, once; null when the
  /// step was not reached from the start page in this run.
  static Uri? takeLaunchedFrom(String activityId) =>
      _launchedFrom.remove(activityId);

  /// Forget the choice for [activityId], once its session exists.
  static void consume(String activityId) {
    _choices.remove(activityId);
    _launchedFrom.remove(activityId);
    if (_resume == activityId) _resume = null;
  }

  /// Forget every choice — on logout or account switch.
  static void clear() {
    _choices.clear();
    _launchedFrom.clear();
    _resume = null;
  }
}
