class PangeaEventTypes {
  static const construct = "pangea.construct";
  static const userSetLemmaInfo = "p.user_lemma_info";
  static const activityRoomIds = "pangea.activity_room_ids";
  static const analyticsStatus = "pangea.analytics.status";

  static const tokens = "pangea.tokens";
  static const choreoRecord = "pangea.record";
  static const representation = "pangea.representation";
  static const sttTranslation = "pangea.stt_translation";
  static const textToSpeech = "pangea.text_to_speech";

  /// A call that happened in this room: when, how long, and whether it carried
  /// video. Written once when the call ends, and it is what a call's speaking
  /// analytics are anchored to — construct uses need an event id, and a call has
  /// no other event to point at.
  static const call = "pangea.call";

  /// Turning down a call, sent to the room so the caller stops ringing and both
  /// sides can show what happened. Named for MSC4310, which defines exactly this
  /// for MatrixRTC and is implemented in Element Call under the same unstable
  /// prefix — so a Matrix client that speaks it will understand ours.
  /// A call announcing itself so the other side rings. A timeline event
  /// because state changes do not fire push rules — MSC4075, matching what
  /// Element Call sends today.
  static const callNotification = "org.matrix.msc4075.rtc.notification";

  static const callDecline = "org.matrix.msc4310.rtc.decline";

  static const botOptions = "pangea.bot_options";
  static const capacity = "pangea.capacity";

  static const activityPlan = "pangea.activity_plan";
  static const activityRole = "pangea.activity_roles";
  static const activitySummary = "pangea.activity_summary";

  /// One player's XP in an activity session so far (#9930): the number their
  /// goal header shows, sent by their app as it changes, so the other
  /// players' session board can show it. A timeline event, not a slot of
  /// [activitySummary]: any learner may send one in a roleplay or a
  /// discussion, while apps that predate the board read every summary write
  /// as a card landing (confetti) and as the chat list's newest line. Those
  /// apps hide this type and ignore it.
  static const sessionXp = "pangea.session_xp";

  /// Timeline event a client sends into a course space when its seat claim (or
  /// the bot's, on its behalf) fills the last open role of a session listed
  /// there. Coursemates never sync the session room, so this is the sync tick
  /// that re-runs their joinable-session discovery and drops the now-full
  /// session from their course page (#8735). A custom type rather than
  /// m.room.message: it matches no push rule, so it never notifies or badges.
  static const activitySessionFilled = "pangea.activity_session_filled";

  /// Written once by the room admin when they choose "play with bot", marking
  /// the bot as a deliberate activity participant. Its presence is the bot's gate
  /// to claim a role; without it the bot stays idle or moderates silently. Admin-
  /// only and written in one place, so no write-permission risk. See issue #7027.
  static const botParticipant = "pangea.bot_participant";

  static const orchestratorOutput = "pangea.orchestrator_output";
  static const orchestratorAwardedGoals = "pangea.orchestrator_awarded_goals";

  static const report = 'm.report';
  static const textToSpeechRule = "p.rule.text_to_speech";
  static const analyticsInviteRule = "p.rule.analytics_invite";
  static const missedCallRule = "p.rule.missed_call";
  static const analyticsInviteContent = "p.analytics_request";

  /// A practice exercise that is related to a message
  static const pangeaActivity = "pangea.activity_res";

  /// Profile information related to a user's analytics
  static const profileAnalytics = "pangea.analytics_profile";

  /// Relates to course plans
  static const coursePlan = "pangea.course_plan";
  // deprecated, no longer used in client, used to filter out of permissions list
  static const courseUser = "p.course_user";
  static const teacherMode = "pangea.teacher_mode";

  /// A course's own copy of its Can-Do list, notes and due dates
  /// (content-studio.instructions.md). Separate from [teacherMode] so an app
  /// that rewrites teacher settings can never wipe it.
  static const courseMissions = "pangea.course_missions";
  static const courseChatList = "pangea.course_chat_list";
  static const courseSettings = "pangea.course_settings";

  /// A Protected course's management state: `protected` and its controls
  /// (managed-accounts.instructions.md).
  static const courseManagement = "pangea.course_management";

  /// Whether the learner shares their analytics with a course, or who asked
  /// them to: in their analytics room, keyed by the course's room id, written
  /// by the chat server (course-analytics-access.instructions.md).
  static const courseShare = "pangea.course_share";

  static const analyticsSettings = "pangea.analytics_settings";

  /// One course's Mission figures as the learner's app shows them, in their
  /// analytics room and keyed by the course room id, for the teacher
  /// dashboard (client#9643).
  static const courseProgress = "pangea.course_progress";

  /// Where an undated course's ship is: the busiest stop, written by the
  /// homeserver (pangeachat/.github#780). `{stop, from_stop, since}`.
  static const coursePosition = "pangea.course_position";

  /// The course's affiliated institution, set by a course admin from the
  /// admin dashboard: `{"name": ..., "id"?: "ror:…" | "nces:…"}`.
  static const courseInstitution = "pangea.course_institution";

  /// The Missions a teacher opened for one student ahead of the itinerary
  /// (state key: the student's user id). `{open: [<Mission id>]}`.
  static const courseAccess = "pangea.course_access";

  /// The learner's best XP and stars on every Can-Do in one language, in that
  /// language's analytics room: their own record, not any course's (#10087).
  static const canDoStars = "pangea.can_do_stars";

  static const regenerationRequest = "pangea.regeneration_request";

  /// A notice the engagement runner sends into a learner's bot DM.
  static const botNotice = "p.room.notice";
  static const botNotificationOpened = "p.room.notice.opened";

  static const knockedRooms = 'org.pangea.knocked_rooms';

  /// Retired: read only to carry an old email opt-out into
  /// [communicationPreferences].
  static const legacyNotificationSettings = 'org.pangea.notification_settings';
  static const communicationPreferences = 'pangea.communication_preferences';

  /// Account data the admin dashboard writes: the session rooms it joined this
  /// user to so they could review them. Kept on the account, not in the room,
  /// because a profile change rewrites the user's membership in every room and
  /// would erase a mark kept there (activities.instructions.md, "Activity
  /// session chat list rows").
  static const adminReviewRooms = 'pangea.admin_review';

  /// Room account data on a discussion room: the learner's own notification
  /// setting for it from before they tapped "I'm done", which mutes it, so
  /// "Wait, I'm not done" puts back what they had rather than a default.
  static const discussionPushRuleBeforeEnd =
      'pangea.discussion_push_rule_before_end';

  static const firstBotDMMessage = "pangea_first_bot_dm_message";

  static const onboardingSettings = "org.pangea.onboarding_settings";

  /// The entitlement refs of the given Pro this account has been told about,
  /// so each gift is announced once across its devices
  /// (subscriptions.instructions.md § Managing a subscription).
  static const announcedProGifts = "org.pangea.announced_pro_gifts";

  /// Whether this account's onboarding started and finished, so an unfinished
  /// one resumes (onboarding.instructions.md). Kept apart from
  /// [onboardingSettings]: the finished mark is written right after the trial
  /// page's flag, and writing it there from this device's older copy would
  /// undo that flag.
  static const onboardingProgress = "org.pangea.onboarding_progress";

  /// The learner's journey steps and app-ask history, read by the engagement
  /// system (engagement analytics.instructions.md, Journey-checklist
  /// state). Its own event so older clients, which rewrite the profile event
  /// whole, never erase it.
  static const journeyChecklist = 'pangea.journey_checklist';
}
