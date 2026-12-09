import 'package:country_picker/country_picker.dart';

import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// The part of a learner's profile that other people can read: their level
/// and XP offset in each language, banked goal total, country and bio. Stored on the
/// Matrix user profile, which the homeserver serves to anyone who asks, unlike
/// the account data that holds [Profile] (profile.instructions.md, "What other
/// people can see").
class PublicProfileModel {
  final AnalyticsProfileModel analytics;
  final String? country;
  final String? about;

  const PublicProfileModel({required this.analytics, this.country, this.about});

  String? get countryEmoji =>
      country != null ? CountryService().findByName(country!)?.flagEmoji : null;

  Map<String, dynamic> toJson() {
    final json = analytics.toJson();

    if (country != null) {
      json[UserConstants.userCountry] = country;
    }

    if (about != null) {
      json[UserConstants.userAbout] = about;
    }

    return json;
  }

  factory PublicProfileModel.fromJson(Map<String, dynamic> json) {
    final analytics = AnalyticsProfileModel.fromJson(json);

    final profileJson =
        json[PangeaEventTypes.profileAnalytics] as Map<String, dynamic>?;

    final String? country = profileJson != null
        ? profileJson[UserConstants.userCountry]
        : null;
    final String? about = profileJson != null
        ? profileJson[UserConstants.userAbout]
        : null;

    return PublicProfileModel(
      analytics: analytics,
      country: country,
      about: about,
    );
  }
}
