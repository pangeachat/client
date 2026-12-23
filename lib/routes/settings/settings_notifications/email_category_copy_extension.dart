import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/l10n/l10n.dart';

extension EmailCategoryCopyExtension on EmailCategory {
  String title(L10n l10n) => switch (this) {
    EmailCategory.missedMessage => l10n.emailMissedMessagesTitle,
    EmailCategory.courseInvite => l10n.emailCourseInvitesTitle,
    EmailCategory.activityNudges => l10n.emailActivityRemindersTitle,
    EmailCategory.suggestions => l10n.emailSuggestionsTitle,
    EmailCategory.classMessages => l10n.emailClassMessagesTitle,
    EmailCategory.onboardingNudges => l10n.emailGettingStartedTitle,
    EmailCategory.trialMarketing => l10n.emailProOffersTitle,
    EmailCategory.campaigns => l10n.emailNewsTitle,
    EmailCategory.teacherSetup => l10n.emailCourseSetupTitle,
    EmailCategory.weeklyClassReport => l10n.emailWeeklyClassReportTitle,
  };

  String description(L10n l10n) => switch (this) {
    EmailCategory.missedMessage => l10n.emailMissedMessagesDesc,
    EmailCategory.courseInvite => l10n.emailCourseInvitesDesc,
    EmailCategory.activityNudges => l10n.emailActivityRemindersDesc,
    EmailCategory.suggestions => l10n.emailSuggestionsDesc,
    EmailCategory.classMessages => l10n.emailClassMessagesDesc,
    EmailCategory.onboardingNudges => l10n.emailGettingStartedDesc,
    EmailCategory.trialMarketing => l10n.emailProOffersDesc,
    EmailCategory.campaigns => l10n.emailNewsDesc,
    EmailCategory.teacherSetup => l10n.emailCourseSetupDesc,
    EmailCategory.weeklyClassReport => l10n.emailWeeklyClassReportDesc,
  };
}

extension EmailCategoryGroupCopyExtension on EmailCategoryGroup {
  String title(L10n l10n) => switch (this) {
    EmailCategoryGroup.people => l10n.emailGroupPeople,
    EmailCategoryGroup.pangea => l10n.emailGroupPangea,
    EmailCategoryGroup.teachers => l10n.emailGroupTeachers,
  };
}
