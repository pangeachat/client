import 'package:fluffychat/features/activity_sessions/activity_media_block.dart';
import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// Maps an `activities-v2` CMS document to the client's [ActivityPlanModel].
///
/// v3 stores the plan under `res.plan` with snake_case fields and a different
/// roles/goals shape than the legacy choreo activity payload: roles carry a
/// logical `role_id`, and goals live in a plan-level `goals` array linked back
/// to roles by `role_ids`. v3 has no separate `instructions` field.
///
/// The stimulus media (`res.plan.media`) is the polymorphic block list carried
/// through verbatim; its `upload_id`s are raw (unresolved) here. The caller
/// resolves them to CDN URLs via `ActivityMediaRepo` before rendering —
/// `imageURL` shows a placeholder until then.
ActivityPlanModel activityPlanFromV2(Map<String, dynamic> doc) {
  final plan =
      ((doc['res'] as Map?)?['plan'] as Map?)?.cast<String, dynamic>() ??
      const {};
  final req = (doc['req'] as Map?)?.cast<String, dynamic>() ?? const {};

  // Plan-level goals, linked to roles by `role_ids`.
  final planGoals = (plan['goals'] as List? ?? const [])
      .map((g) => (g as Map).cast<String, dynamic>())
      .toList();

  final roles = <String, ActivityRole>{};
  for (final r in (plan['roles'] as List? ?? const [])) {
    final role = (r as Map).cast<String, dynamic>();
    final roleId = (role['role_id'] ?? role['id']) as String;
    final goals = planGoals
        .where((g) => (g['role_ids'] as List? ?? const []).contains(roleId))
        .map(
          (g) => ActivityRoleGoal(
            // `id` is the CMS goals array-row id. The choreo schema declares it
            // optional (null on goals minted before ids were surfaced, and on
            // some canonical rows), so it can arrive null — don't hard-cast to
            // String or the whole plan parse throws and the map goes red. Fall
            // back to the goal text, which is stable and distinct within a role,
            // so goal-completion keying still works the same way per session.
            id: (g['id'] ?? g['goal'] ?? '') as String,
            // Content-derived award identity; the bot awards on this so stars
            // survive owner edits. Null on legacy/unmigrated goals.
            goalSlug: g['goal_slug'] as String?,
            description: (g['goal'] ?? '') as String,
          ),
        )
        .toList();
    roles[roleId] = ActivityRole(
      id: roleId,
      name: (role['name'] ?? '') as String,
      goal: role['goal'] as String?,
      goals: goals,
      avatarUrl: role['avatar_url'] as String?,
    );
  }

  final vocab = (plan['vocab'] as List? ?? const [])
      .map(
        (v) => Vocab(
          lemma: ((v as Map)['lemma'] ?? '') as String,
          pos: (v['pos'] ?? '') as String,
        ),
      )
      .toList();

  final media = (plan['media'] as List? ?? const [])
      .whereType<Map>()
      .map((b) => ActivityMediaBlock.fromCmsBlock(b.cast<String, dynamic>()))
      .toList();

  // Roles are the CMS source of truth for role ids; an empty set means the
  // session can't run and would otherwise be papered over with minted roles
  // whose ids diverge from the bot's. Surface it loudly instead.
  if (roles.isEmpty) {
    ErrorHandler.logError(
      e: "v3 activity plan has no roles — session cannot map the learner's role",
      data: {
        'activityId': plan['activity_id'],
        'title': plan['title'],
        'rawRoles': plan['roles'],
      },
    );
  }

  final cefr = (plan['cefr_level'] ?? req['cefr_level']) as String?;
  final l2 = (plan['l2'] ?? req['target_language'] ?? '') as String;

  final request = ActivityPlanRequest(
    topic: (req['topic_id'] ?? plan['topic_id'] ?? '') as String,
    mode: (plan['mode'] ?? req['mode'] ?? '') as String,
    objective: (plan['learning_objective'] ?? '') as String,
    media: MediaEnum.nan,
    cefrLevel: cefr != null
        ? LanguageLevelTypeEnum.fromString(cefr)
        : LanguageLevelTypeEnum.a1,
    languageOfInstructions: (req['user_l1'] ?? 'en') as String,
    targetLanguage: l2,
    numberOfParticipants: roles.isNotEmpty ? roles.length : 2,
  );

  return ActivityPlanModel(
    activityId: (plan['activity_id'] ?? doc['id']) as String,
    // `version_id` is the choreo fetch's content-signature of the plan;
    // `updatedAt` is the canonical row's version stamp for direct CMS reads.
    // Either pins the session at launch (org activities.instructions.md,
    // "Editing semantics").
    versionId: (doc['version_id'] ?? doc['updatedAt']) as String?,
    // Pin-resolution outcome from the fetch (top-level, like version_id).
    // Absent for direct CMS reads → defaults to "honored".
    usedFallbackVersion: doc['used_fallback_version'] == true,
    fallbackCause: doc['fallback_cause'] as String?,
    // The activity's country (top-level, like version_id); absent for direct
    // CMS reads.
    country: doc['country'] as String?,
    req: request,
    title: (plan['title'] ?? '') as String,
    description: plan['description'] as String?,
    learningObjective: (plan['learning_objective'] ?? '') as String,
    instructions: '', // v3 activities carry no separate instructions field
    vocab: vocab,
    media: media,
    roles: roles.isEmpty ? null : roles,
    // Aggregate learner rating, merged onto the served plan by the choreo
    // fetch (up-fraction 0..1 + rater count).
    ratingAverage: (plan['rating_average'] as num?)?.toDouble(),
    ratingCount: (plan['rating_count'] as num?)?.toInt(),
    // Who is credited on screen. A plain-text MXID on the wire — no service
    // resolves the owner's name for us, the client reads their Matrix profile
    // (`ContentCreatorChip`). Required on both sides of this contract, so its
    // absence is a break rather than a legacy shape — see `_ownerIdOf`.
    ownerId: _ownerIdOf(plan, (plan['activity_id'] ?? doc['id']) as String?),
  );
}

/// The activity's owner MXID, or null with the break reported.
///
/// `user_id` is REQUIRED on both sides of this contract — `required: true` on
/// the CMS collection, and a non-optional `str` on choreo's `ActivityPlan` —
/// so a missing value is a contract break, not an older row shape. Returning
/// null silently would land it in a benign value ("credit nobody"), which
/// error-handling.instructions.md forbids: a path returns the intended result
/// or reports the error, never something harmless in between. Rendering still
/// degrades to no credit, which is the safe direction — never to Pangea.
String? _ownerIdOf(Map<String, dynamic> plan, String? activityId) {
  final owner = plan['user_id'] as String?;
  if (owner == null || owner.trim().isEmpty) {
    ErrorHandler.logError(
      e: 'v3 activity plan has no user_id — activity renders uncredited',
      data: {'activityId': activityId, 'title': plan['title']},
    );
    return null;
  }
  return owner;
}
