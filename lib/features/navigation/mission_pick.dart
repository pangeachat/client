import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';

/// Picking a Mission from the stars.
///
/// The pick rides the URL (`?mission=`), and a URL change re-runs routing and
/// rebuilds the whole workspace, map included: long enough that the stars
/// would visibly wait on it. So the stars and the Mission card show the pick
/// at once from here, and the URL is written after that frame has painted.
/// The URL stays the one record: the pick held here is dropped as soon as the
/// URL carries it, or moves somewhere else (back, forward, another link).
class MissionPick {
  MissionPick._();

  static final ValueNotifier<({String place, String? from, String id})?>
  _pending = ValueNotifier(null);

  /// Where [uri] is, leaving out which Mission it shows: a pick belongs to
  /// the course it was made on, so any other navigation drops it.
  static String _place(Uri uri) => uri
      .replace(
        queryParameters: {
          for (final MapEntry(:key, :value) in uri.queryParametersAll.entries)
            if (key != 'mission') key: value,
        },
      )
      .toString();

  /// Notifies when [shown] may have changed without a URL change.
  static Listenable get listenable => _pending;

  /// The Mission to show for [uri]: the pick on its way to the URL, else the
  /// URL's own ([selectedMissionIdFor]).
  static String? shown(Uri uri) {
    final inUrl = selectedMissionIdFor(uri);
    final pending = _pending.value;
    if (pending == null) return inUrl;
    if (inUrl == pending.from && _place(uri) == pending.place) {
      return pending.id;
    }
    // The URL caught up, or went elsewhere: it wins.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (identical(_pending.value, pending)) _pending.value = null;
    });
    return inUrl;
  }

  /// Show [missionId] now and write it to the URL once that has painted.
  static void pick(BuildContext context, String missionId) {
    final router = GoRouter.of(context);
    final uri = GoRouterState.of(context).uri;
    final from = selectedMissionIdFor(uri);
    if (from == missionId && _pending.value == null) return;
    final pending = (place: _place(uri), from: from, id: missionId);
    _pending.value = pending;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      // A timer, so the browser paints the frame before routing runs.
      Future<void>(() {
        // A later pick replaced this one; only the last is written.
        if (!identical(_pending.value, pending)) return;
        final current = router.routerDelegate.currentConfiguration.uri;
        if (selectedMissionIdFor(current) != from ||
            _place(current) != pending.place) {
          _pending.value = null;
          return;
        }
        router.go(WorkspaceNav.selectMission(current, missionId));
      });
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @visibleForTesting
  static void reset() => _pending.value = null;
}
