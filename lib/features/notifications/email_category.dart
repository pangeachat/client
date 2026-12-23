/// The kinds of Pangea email a person can refuse. The wire names are the
/// engagement catalog's categories, which the Synapse module and the CMS
/// contact record share.
enum EmailCategory {
  missedMessage('missed_message', EmailCategoryGroup.people),
  courseInvite('course_invite', EmailCategoryGroup.people),
  activityNudges('activity_nudges', EmailCategoryGroup.pangea),
  suggestions('suggestions', EmailCategoryGroup.pangea),
  classMessages('class_messages', EmailCategoryGroup.pangea),
  onboardingNudges('onboarding_nudges', EmailCategoryGroup.pangea),
  trialMarketing('trial_marketing', EmailCategoryGroup.pangea),
  campaigns('campaigns', EmailCategoryGroup.pangea),
  teacherSetup('teacher_setup', EmailCategoryGroup.teachers),
  weeklyClassReport('weekly_class_report', EmailCategoryGroup.teachers);

  final String wireName;
  final EmailCategoryGroup group;

  const EmailCategory(this.wireName, this.group);

  /// The pause stops what Pangea sends by itself. Email caused by a person
  /// writing to or inviting the learner keeps arriving.
  bool get coveredByPause => group != EmailCategoryGroup.people;

  /// The contact record keeps no missed-message refusal: that email is
  /// Synapse's own and only the account can refuse it.
  bool get contactCanRefuse => this != missedMessage;

  static List<EmailCategory> inGroup(EmailCategoryGroup group) =>
      values.where((category) => category.group == group).toList();
}

enum EmailCategoryGroup { people, pangea, teachers }
