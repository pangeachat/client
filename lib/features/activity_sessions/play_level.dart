import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Whether the play screen offers Hard and a session may be created as Hard.
/// This is the one place that decides it. Set it to false to hide Hard again:
/// the screen then shows Easy and Medium and nothing in the app writes `hard`
/// into a session.
const bool hardAvailable = true;

/// How a learner chose to play an activity session: what the starter picked
/// on the "How do you want to play?" screen, stored on the session as
/// `play_level` in its `pangea.activity_plan` content.
enum PlayLevel {
  /// Text and voice messages, writing assistance on. Today's behaviour.
  easy,

  /// Text and voice messages, writing assistance off.
  medium,

  /// A voice or video call, no help.
  hard;

  /// The string stored on the session.
  String get value => name;

  /// Hard is a call between two people, so it is offered only to an activity
  /// of exactly this many seats, and only while [hardAvailable].
  static const int hardSeatCount = 2;

  /// Whether Hard can be offered or stored for an activity of [seats] seats.
  static bool hardOffered(int seats, {bool available = hardAvailable}) =>
      available && seats == hardSeatCount;

  /// The levels the play screen offers an activity of [seats] seats: Easy and
  /// Medium always, Hard only where [hardOffered], whether played with others
  /// or with Pangea Bot (a live voice call with the bot, Phase 3).
  static List<PlayLevel> offeredFor(
    int seats, {
    bool available = hardAvailable,
  }) => [easy, medium, if (hardOffered(seats, available: available)) hard];

  /// Reads a stored `play_level`. Absent, or any value this client does not
  /// know, reads as [easy]: sessions made before the choice existed, and
  /// sessions written by a newer client with a level added later.
  static PlayLevel fromValue(Object? stored) {
    for (final level in values) {
      if (level.value == stored) return level;
    }
    return easy;
  }

  /// The level to write into a new session of [seats] seats for the
  /// learner's [chosen] one. Hard is written only where it is offered
  /// ([hardOffered]); a Hard that gets here otherwise is a bug in the caller,
  /// so it is logged and written as easy rather than creating a session
  /// nobody can play by call.
  static PlayLevel storedFor(
    PlayLevel chosen, {
    required int seats,
    bool hardAvailableNow = hardAvailable,
  }) {
    if (chosen == hard && !hardOffered(seats, available: hardAvailableNow)) {
      ErrorHandler.logError(
        e: 'Hard play level requested where it is not offered',
        data: {'chosen': chosen.value, 'seats': seats},
      );
      return easy;
    }
    return chosen;
  }

  /// The level an activity's card names, only where it is true: the
  /// learner's own ongoing session's level ([own]); else, of the sessions
  /// open to join ([open]), the one level they all share; else none (mixed
  /// levels, or nothing open). A level belongs to a session, not to an
  /// activity.
  static PlayLevel? shownOnCard({
    PlayLevel? own,
    Iterable<PlayLevel> open = const [],
  }) {
    if (own != null) return own;
    final levels = open.toSet();
    return levels.length == 1 ? levels.single : null;
  }

  /// What one fully earned goal pays in a session started at this level, for
  /// the session to save. A session's own figure is read from the session
  /// (`Room.goalXp`), never from its level.
  int get goalXp => switch (this) {
    easy => kGoalXp,
    medium => 2 * kGoalXp,
    hard => 3 * kGoalXp,
  };

  /// Reads a session's saved `goal_xp`: [kGoalXp] when it is absent, as in a
  /// session made before goals paid by level, or no level's figure.
  static int goalXpFromStored(Object? stored) => values
      .map((level) => level.goalXp)
      .firstWhere((xp) => xp == stored, orElse: () => kGoalXp);

  /// Whether writing assistance runs in a session played at this level.
  bool get writingAssistanceOn => this == easy;

  /// Whether a message's toolbar may translate it (text or speech) in a
  /// session played at this level. Medium is word help only, so its translate
  /// buttons show disabled. Hard is left as it was.
  bool get readingTranslationOn => this != medium;

  String title(L10n l10n) => switch (this) {
    easy => l10n.playLevelEasy,
    medium => l10n.playLevelMedium,
    hard => l10n.playLevelHard,
  };

  String description(L10n l10n) => switch (this) {
    easy => l10n.playLevelEasyDescription,
    medium => l10n.playLevelMediumDescription,
    hard => l10n.playLevelHardDescription,
  };

  /// The few words under the level's name on its tile, there every time the
  /// choice is shown: the walkthrough that reads out [description] shows once.
  String tileLine(L10n l10n) => switch (this) {
    easy => l10n.playLevelEasyTileLine,
    medium => l10n.playLevelMediumTileLine,
    hard => l10n.playLevelHardTileLine,
  };
}

/// Remembers the level the learner picked on the play screen, across the hop
/// from the start page to the role picker, so the session it launches stores
/// it. In memory only, like `PlayWithBotIntent`; unlike it there is no expiry:
/// the role picker is reached only through a start, and every start sets the
/// level again, so one left behind by an abandoned start is overwritten before
/// it can be read. A failed launch leaves it in place so Confirm retries with
/// the same choice.
class PlayLevelIntent {
  static final Map<String, PlayLevel> _levels = {};

  static void set(String activityId, PlayLevel level) =>
      _levels[activityId] = level;

  /// The level chosen for [activityId], [PlayLevel.easy] when none was.
  static PlayLevel peek(String activityId) =>
      _levels[activityId] ?? PlayLevel.easy;

  /// Forget the choice for [activityId], once its session exists.
  static void consume(String activityId) => _levels.remove(activityId);

  /// Forget every choice — on logout or account switch.
  static void clear() => _levels.clear();
}
