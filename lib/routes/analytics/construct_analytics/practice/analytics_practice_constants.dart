class AnalyticsPracticeConstants {
  /// The speed bonus allows this long per exercise the session plans, so a
  /// longer session can earn it too (Will, 2026-12-30).
  static const int bonusSecondsPerExercise = 6;

  /// How many exercises a session has until the learner picks another number
  /// on the start page's slider, which moves in steps of [groupSizeStep] up to
  /// [maxGroupSize], or to as many as there is material for (Will,
  /// 2026-12-30).
  static const int practiceGroupSize = 10;
  static const int groupSizeStep = 10;
  static const int maxGroupSize = 50;

  /// How many exercises are made ready ahead of the one on screen, so a long
  /// session does not ask for all of its content at once.
  static const int exercisesAhead = 10;
  static const int errorBufferSize = 5;

  /// How many exercises a session of [size] may try, where there is material
  /// for them: one spare each, so that words with nothing to ask, such as one
  /// with no emojis to choose from, seldom leave it short.
  static int maxAttempts(int size) => size * 2;
  static const int maxHints = 5;
  static const Duration recentPracticeCooldown = Duration(hours: 24);

  /// How long a right answer stays on screen before practice moves on. Message
  /// practice holds its answers for the same beat, so the two feel alike.
  static const Duration correctAnswerHold = Duration(milliseconds: 1000);

  /// How long a live session may sit without user interaction before it is
  /// auto-ended. See practice-exercises.instructions.md, "A session's life".
  static const Duration idleTimeout = Duration(minutes: 30);
  static const int minAttemptsToBypassRecentCooldown = 2;
  static const double incorrectRatioToBypassRecentCooldown = 0.5;
  static const int consecutiveCorrectToEndRetry = 2;

  /// The most words a read-aloud item asks the learner to read: a window of
  /// the example message around the target word. See
  /// speaking-practice.instructions.md.
  static const int readAloudMaxWords = 8;

  /// The most words a listening item asks for besides its own.
  static const int listeningMaxOtherAnswers = 3;

  /// How likely an item is to be picked, next to the one ranked just above
  /// it. At 0.85 the best ranked of 55 is in 9 of 10 sessions of ten,
  /// and the fifteenth in 1 of 4 (Will, 2026-12-31).
  static const double rankWeight = 0.85;

  static int get targetsToGenerate => practiceGroupSize + errorBufferSize;

  /// Enough material for the longest session to practise only one type.
  static int get targetsPerType => maxGroupSize + errorBufferSize;
}
