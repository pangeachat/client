import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/quests/repo/activity_v2_mapper.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';

/// Response of `GET /choreo/v2/activity/{id}` — the localized plan body plus
/// fetch metadata (`{ plan, version_id, l1, used_fallback }`).
///
/// Stores the **raw** choreo `plan` body, not the mapped model: the raw body
/// round-trips losslessly through [toJson]/[fromJson] for disk persistence and
/// keeps stable `upload_id`s (CDN urls are resolved at display, never cached).
/// [plan] maps it to an [ActivityPlanModel] on demand (cheap).
class ActivityPlanFetchResponse extends BaseResponse {
  final Map<String, dynamic> rawPlan;
  final String? l1;
  final String? versionId;
  final bool usedFallback;
  // True when the pinned version was unavailable (evicted) and the latest was
  // served instead. Distinct from [usedFallback] (an L1-translation miss).
  final bool usedFallbackVersion;
  // Why the read degraded (e.g. version_evicted, l1_missing); null on a clean
  // pin hit. Carried into the model for the `fallback_cause` analytics dimension.
  final String? fallbackCause;
  // The plan is still the original: the server is translating it into [l1], and
  // a later read has it (pangeachat/2-step-choreographer#3104).
  final bool translationPending;
  // The ISO code of the activity's country (`MX`); null with no listed city.
  final String? country;

  ActivityPlanFetchResponse({
    required this.rawPlan,
    this.l1,
    this.versionId,
    this.usedFallback = false,
    this.usedFallbackVersion = false,
    this.fallbackCause,
    this.translationPending = false,
    this.country,
  });

  /// The plan body mapped into the client model (media `upload_id`s unresolved).
  ActivityPlanModel get plan => activityPlanFromV2({
    'res': {'plan': rawPlan},
    'req': {'user_l1': l1},
    'version_id': versionId,
    'used_fallback_version': usedFallbackVersion,
    'fallback_cause': fallbackCause,
    'country': country,
  });

  factory ActivityPlanFetchResponse.fromJson(Map<String, dynamic> json) {
    final rawPlan = (json['plan'] as Map?)?.cast<String, dynamic>() ?? const {};
    return ActivityPlanFetchResponse(
      rawPlan: rawPlan,
      l1: json['l1'] as String?,
      versionId: json['version_id'] as String?,
      usedFallback: json['used_fallback'] == true,
      usedFallbackVersion: json['used_fallback_version'] == true,
      fallbackCause: json['fallback_cause'] as String?,
      translationPending: json['translation_pending'] == true,
      country: json['country'] as String?,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'plan': rawPlan,
    'l1': l1,
    'version_id': versionId,
    'used_fallback': usedFallback,
    'used_fallback_version': usedFallbackVersion,
    'fallback_cause': fallbackCause,
    'translation_pending': translationPending,
    'country': country,
  };
}
