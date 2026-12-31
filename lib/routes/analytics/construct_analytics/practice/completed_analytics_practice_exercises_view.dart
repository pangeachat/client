import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/offline_practice_note.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_xp_breakdown.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

class CompletedAnalyticsPracticeExercisesView extends StatelessWidget {
  final AnalyticsPracticeSessionModel session;

  /// Null until the session's last uses are recorded and measuring starts.
  final Future<PracticeSessionXp>? earnedXp;
  final VoidCallback launchSession;
  final Future<double> levelProgress;

  const CompletedAnalyticsPracticeExercisesView({
    required this.session,
    required this.earnedXp,
    required this.launchSession,
    required this.levelProgress,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final username =
        Matrix.of(context).client.userID?.split(':').first.substring(1) ?? '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16, right: 16, left: 16),
      child: SingleChildScrollView(
        child: Column(
          spacing: 32.0,
          children: [
            Text(
              session.getCompletionMessage(context),
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            FutureBuilder(
              future: Matrix.of(context).client.fetchOwnProfile(),
              builder: (context, snapshot) {
                final avatarUrl = snapshot.data?.avatarUrl;
                return Avatar(
                  name: username,
                  showPresence: false,
                  size: 100,
                  mxContent: avatarUrl,
                  userId: Matrix.of(context).client.userID,
                );
              },
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400.0),
              child: FutureBuilder<PracticeSessionXp>(
                future: earnedXp,
                builder: (context, snapshot) => PracticeXpBreakdown(
                  // A failure is reported where the XP is measured.
                  xp: snapshot.data,
                  loading: !snapshot.hasError,
                  accuracy: session.state.accuracy,
                  elapsedSeconds: session.state.elapsedSeconds,
                ),
              ),
            ),
            const OfflinePracticeNote.completed(),
            Column(
              spacing: 16.0,
              children: [
                //expanded row button
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12.0,
                      vertical: 8.0,
                    ),
                  ),
                  onPressed: launchSession,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [Text(L10n.of(context).anotherRound)],
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12.0,
                      vertical: 8.0,
                    ),
                  ),
                  onPressed: () {
                    // #7227: return to the analytics page the practice was
                    // launched from (vocab or grammar) via the world_v2 token,
                    // not the dead legacy `/rooms/analytics/...` path. Practice
                    // is a right-column takeover, so swap it back for the
                    // matching analytics summary tab.
                    context.go(
                      WorkspaceNav.openAnalytics(
                        GoRouterState.of(context).uri,
                        subpage: session.type.indicator,
                      ),
                    );
                  },
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [Text(L10n.of(context).done)],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
