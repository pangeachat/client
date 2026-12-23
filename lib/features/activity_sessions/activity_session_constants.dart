class ActivitySessionConstants {
  static const String plusIconPath = "add_icon.svg";
  static const String crayonIconPath = "make_your_own_icon.svg";
  static const String modeImageFileStart = "activityplanner_mode_";
  static const String makeActivityAssetPath = "Spark+imaginative.png";
  static const String endActivityAssetPath = "EndActivityMsg.png";

  static const String activityPlanRequest = 'req';
  static const String activityPlanTitle = 'title';
  static const String description = 'description';
  static const String duration = 'duration';
  static const String activityPlanLocation = 'location';
  static const String activityPlanLearningObjective = 'learning_objective';
  static const String activityPlanInstructions = 'instructions';
  static const String activityPlanVocab = 'vocab';
  static const String activityPlanImageURL = 'image_url';
  static const String activityPlanMedia = 'media';
  static const String activityId = 'activity_id';
  static const String activityPlanEndAt = 'end_at';

  /// The plan's owner MXID (`res.plan.user_id`) — who is credited on screen
  /// for the activity. Plain text on the wire and stored verbatim: no service
  /// resolves anything about the owner, the client reads their Matrix profile.
  /// `@system:pangea.chat` means Pangea itself owns it.
  static const String activityPlanUserId = 'user_id';

  /// `pangea.activity_session_filled` content: the session room that filled
  /// (its `activity_id` rides under [activityId]).
  static const String sessionRoomId = 'session_room_id';

  /// Reference-shape `pangea.activity_plan` state event fields. The session
  /// room stores `{ activity_id, version_id, source_course_id? }` and the plan
  /// body is fetched live through choreo.
  static const String versionId = 'version_id';
  static const String sourceCourseId = 'source_course_id';

  /// How the session is played (`easy`, `medium` or `hard`), written once into
  /// the `pangea.activity_plan` content at creation. Absent reads as easy.
  static const String playLevel = 'play_level';

  /// What one fully earned goal of the session pays (`PlayLevel.goalXp`),
  /// written once into the `pangea.activity_plan` content at creation, so a
  /// session never changes value. Absent reads as `kGoalXp`.
  static const String goalXp = 'goal_xp';

  /// The one Can-Do the session's XP counts toward, written once into the
  /// `pangea.activity_plan` content at creation; null when its activity is
  /// tied to none. Absent in a session made before Can-Dos were saved.
  static const String canDoId = 'can_do_id';

  // Pin-resolution outcome carried alongside the plan for analytics: whether
  // the pinned version was evicted (latest served instead) and why it degraded.
  static const String usedFallbackVersion = 'used_fallback_version';
  static const String fallbackCause = 'fallback_cause';

  static const String activityRequestTopic = 'topic';
  static const String activityRequestObjective = 'objective';
  static const String activityRequestMedia = 'media';
  static const String activityRequestCefrLevel = 'activity_cefr_level';
  static const String activityRequestLanguageOfInstructions =
      'language_of_instructions';
  static const String activityRequestCount = 'count';
  static const String activityRequestNumberOfParticipants =
      'number_of_participants';

  static String goalMenuStarTargetId(String goalId) =>
      "goal-display-star-$goalId";
}
