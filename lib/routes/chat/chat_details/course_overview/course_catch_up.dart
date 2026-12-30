import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/pangea/spaces/knocking_users_builder.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/chat_details/space_analytics/analytics_requests_builder.dart';
import 'package:fluffychat/routes/chat/chat_details/space_analytics/space_analytics_requested_dialog.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/users/member_actions.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';

/// The course page's Catch up section (attention-badges.instructions.md,
/// "Catch up"): one standalone row per thing in this course that wants an
/// answer, each with its action as a button at its end. Renders nothing when
/// nothing is waiting.
///
/// Row sources, in order: the course ping a coursemate sent to gather players
/// (#8944), analytics-access requests from course admins
/// ([AnalyticsRequestsBuilder]) and, for an admin, requests to join the course
/// ([KnockingUsersBuilder], which hands everyone else an empty list).
///
/// The rows have no fixed count, so they are one Tab stop with the arrow keys
/// moving through their controls (accessibility.instructions.md, "One Tab stop
/// per list").
class CourseCatchUp extends StatelessWidget {
  /// The space under the last row, on top of the gap between rows.
  static const double bottomGap = 12.0;

  final Room room;

  const CourseCatchUp({required this.room, super.key});

  /// Open the pinged activity bound to the session the ping named, so the
  /// learner lands on the seat the host was recruiting for rather than on a
  /// fresh session of the same activity. Immersive in-course open, the same
  /// producer the course plan's cards use.
  void _openPingedActivity(BuildContext context, CoursePing ping) {
    // Acted on here as well as by the page it opens: with that page already
    // open on this session, going to it again builds nothing.
    unawaited(
      CoursePingStore.of(room.client).actOn(
        ping.activityId,
        courseId: room.id,
        sessionRoomId: ping.sessionRoomId,
      ),
    );
    context.go(
      WorkspaceNav.openCourseActivity(
        room.id,
        ping.activityId,
        roomId: ping.sessionRoomId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pings = CoursePingStore.of(room.client);
    return ListenableBuilder(
      listenable: pings,
      builder: (context, _) => AnalyticsRequestsBuilder(
        room: room,
        builder: (context, analyticsRequests) => KnockingUsersBuilder(
          room: room,
          builder: (context, knockingUsers) {
            // Never the learner's own: the store holds only coursemates'.
            final ping = pings.pingOf(room.id);

            // Keyed by what the row is about, so answering one row leaves the
            // others' state and focus where they were.
            final rows = <Widget>[
              if (ping != null)
                _CatchUpPingRow(
                  key: const ValueKey(_CatchUpPingRow.rovingId),
                  room: room,
                  ping: ping,
                  onJoin: () => _openPingedActivity(context, ping),
                ),
              for (final admin in analyticsRequests.keys)
                _CatchUpAnalyticsRow(
                  key: ValueKey(_CatchUpAnalyticsRow.rovingIdFor(admin)),
                  user: admin,
                  onReview: () => SpaceAnalyticsRequestedDialog.show(
                    context,
                    room,
                    analyticsRequests,
                  ),
                ),
              for (final user in knockingUsers)
                _CatchUpJoinRequestRow(
                  key: ValueKey(_CatchUpJoinRequestRow.rovingIdsFor(user).last),
                  user: user,
                  room: room,
                ),
            ];
            if (rows.isEmpty) return const SizedBox.shrink();

            return Semantics(
              label: L10n.of(context).catchUp,
              container: true,
              child: RovingFocusGroup(
                ids: [
                  if (ping != null) _CatchUpPingRow.rovingId,
                  for (final admin in analyticsRequests.keys)
                    _CatchUpAnalyticsRow.rovingIdFor(admin),
                  for (final user in knockingUsers)
                    ..._CatchUpJoinRequestRow.rovingIdsFor(user),
                ],
                // Sets the rows apart from the course content under them.
                child: Padding(
                  padding: const EdgeInsets.only(bottom: bottomGap),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The look every Catch up row shares: a gold-tinted box of its own holding
/// [leading], a [title] over a [subtitle], and the row's one action as a
/// button at its end.
class _CatchUpRow extends StatelessWidget {
  static const double avatarSize = 34.0;

  /// The most of a row's width its button may take beside the text; a wider
  /// button goes under the text.
  static const double maxActionWidthFraction = 0.45;

  static const double actionHorizontalPadding = 16.0;

  final Widget leading;
  final String title;
  final String subtitle;
  final String actionLabel;
  final String actionRovingId;
  final VoidCallback onAction;

  const _CatchUpRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.actionRovingId,
    required this.onAction,
  });

  /// Whether the button, with its label on one line, fits beside the row's
  /// text in a row [rowWidth] wide.
  bool _actionFitsBeside(BuildContext context, double rowWidth) {
    final style = Theme.of(context).textTheme.labelLarge;
    final label = TextPainter(
      text: TextSpan(text: actionLabel, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = label.width + actionHorizontalPadding * 2;
    label.dispose();
    return width <= rowWidth * maxActionWidthFraction;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final action = FilledButton.tonal(
      focusNode: RovingFocusGroup.nodeOf(context, actionRovingId),
      onPressed: onAction,
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(
          horizontal: actionHorizontalPadding,
        ),
      ),
      // Several rows carry the same word, so the spoken name starts with the
      // visible label and adds whose row it is.
      child: Text(
        actionLabel,
        semanticsLabel: '$actionLabel: $title',
        textAlign: TextAlign.center,
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    // Its own node, so a screen reader reads the row's text with the row
    // rather than as part of the section's name.
    return Semantics(
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8.0),
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
        decoration: BoxDecoration(
          color: theme.pangea.goldFixedDim.withAlpha(30),
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
        // A Row lays its button out first, at the label's full width, so a
        // long word at a large text size would leave the row's text nothing.
        // Such a button goes under the text, where its word stays whole.
        child: LayoutBuilder(
          builder: (context, constraints) {
            final beside = _actionFitsBeside(context, constraints.maxWidth);
            final top = Row(
              children: [
                leading,
                const SizedBox(width: 10.0),
                Expanded(child: text),
                if (beside) ...[const SizedBox(width: 10.0), action],
              ],
            );
            if (beside) return top;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                top,
                const SizedBox(height: 4.0),
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The course ping a coursemate sent to gather players for their session
/// (#8944), with Join opening that activity on the session the ping named.
///
/// Names both halves of what a ping is — WHICH activity, and WHO is waiting in
/// it — because either alone leaves the learner deciding blind: an activity
/// with no host does not say anyone is actually there, and a host with no
/// activity does not say what they are asking for.
///
/// The activity title is hydrated through [ActivityPlanRepo] the same way
/// every other surface holding only an activity id does; the ping event
/// carries ids, not a title. The row renders without it while that lands, so
/// a slow plan fetch delays the name, never the row.
class _CatchUpPingRow extends StatelessWidget {
  /// A course carries one ping at a time, so one id serves.
  static const String rovingId = 'ping';

  final Room room;
  final CoursePing ping;
  final VoidCallback onJoin;

  const _CatchUpPingRow({
    required this.room,
    required this.ping,
    required this.onJoin,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    // The sender's name comes from the course's member list, never from the
    // ping body, which is composed in the sender's locale.
    final sender = room.unsafeGetUserFromMemoryOrFallback(ping.senderId);
    final senderName = sender.localizedDisplayname(l10n);
    return ListenableBuilder(
      listenable: ActivityPlanRepo.instance,
      builder: (context, _) {
        // No-op once cached; the repo listener above rebuilds when it lands.
        ActivityPlanRepo.instance.ensure(ping.activityId);
        final title = ActivityPlanRepo.instance
            .cachedPlan(ping.activityId)
            ?.title;
        return _CatchUpRow(
          // The sender's own avatar, marked with the app's one ping glyph, so
          // a ping looks like a ping wherever it is met.
          leading: Semantics(
            label: l10n.pingedLabel,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Avatar(
                  mxContent: sender.avatarUrl,
                  name: senderName,
                  size: _CatchUpRow.avatarSize,
                ),
                const Positioned(
                  right: -2.0,
                  bottom: -2.0,
                  child: CoursePingBadge(size: 16.0),
                ),
              ],
            ),
          ),
          title: title ?? l10n.pingedActivity,
          subtitle: senderName,
          actionLabel: l10n.join,
          actionRovingId: rovingId,
          onAction: onJoin,
        );
      },
    );
  }
}

/// One analytics-access request: the requesting admin, with Review opening
/// the grant-or-deny dialog.
class _CatchUpAnalyticsRow extends StatelessWidget {
  static String rovingIdFor(User user) => 'analytics:${user.id}';

  final User user;
  final VoidCallback onReview;

  const _CatchUpAnalyticsRow({
    required this.user,
    required this.onReview,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final displayname = user.localizedDisplayname(l10n);
    return _CatchUpRow(
      leading: Avatar(
        mxContent: user.avatarUrl,
        name: displayname,
        size: _CatchUpRow.avatarSize,
      ),
      title: displayname,
      subtitle: l10n.adminRequestedAccess,
      actionLabel: l10n.reviewRequest,
      actionRovingId: rovingIdFor(user),
      onAction: onReview,
    );
  }
}

/// One request to join the course: the person asking, with Approve letting
/// them straight in — the same `acceptKnock` invite the member list's Approve
/// issues (#8939). Tapping the avatar opens the member actions menu (profile,
/// a DM, Deny), so an admin can vet a stranger or turn them away (#8462).
class _CatchUpJoinRequestRow extends StatelessWidget {
  /// The row's two controls in reading order: the avatar's member menu, then
  /// Approve.
  static List<String> rovingIdsFor(User user) => [
    'join:${user.id}:menu',
    'join:${user.id}:approve',
  ];

  final User user;
  final Room room;

  const _CatchUpJoinRequestRow({
    required this.user,
    required this.room,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final displayname = user.localizedDisplayname(l10n);
    final rovingIds = rovingIdsFor(user);
    return _CatchUpRow(
      leading: MergeSemantics(
        child: Semantics(
          label: displayname,
          child: Builder(
            builder: (avatarContext) => InkWell(
              focusNode: RovingFocusGroup.nodeOf(
                avatarContext,
                rovingIds.first,
              ),
              customBorder: const CircleBorder(),
              onTap: () => showMemberActionsPopupMenu(
                context: avatarContext,
                user: user,
                room: room,
              ),
              child: ExcludeSemantics(
                child: Avatar(
                  mxContent: user.avatarUrl,
                  name: displayname,
                  size: _CatchUpRow.avatarSize,
                ),
              ),
            ),
          ),
        ),
      ),
      title: displayname,
      subtitle: l10n.knocking,
      actionLabel: l10n.approve,
      actionRovingId: rovingIds.last,
      onAction: () => ApproveMemberAction(user: user).execute(context),
    );
  }
}
