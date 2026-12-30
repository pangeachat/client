import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/world/activity_course_resolver.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Activity detail, rendered as a first-class `left=activity:<id>` panel over the
/// persistent map (world_v2) — hosted by `WorkspaceLeftPanel` like any other left
/// panel, sized by the allocator (#7385), a bottom sheet on narrow. The token
/// param is the activity id; the in-course/standalone/legacy entry points all
/// resolve to that token (see `WorkspaceNav.openCourseActivity` /
/// `LegacyRedirects`). It renders the activity session start flow — it never
/// remounts a second map. Closing drops the activity token, returning to the
/// course-scoped map (or the bare map).
///
/// The one start page serves both hosts — the phone's nav-cavity sheet and
/// the wide screen's floating card — so the platform difference lives in the
/// host, never in the page (activity-start-page.instructions.md, "The sheet
/// and its container").
///
/// The parent course is the active course space when one is selected;
/// otherwise the one joined course that lists the activity, or none when
/// several do or the match is incomplete — you no longer need a course to play
/// (activities.instructions.md, "A running activity is a chat room").
class LeftPanelActivityDetailsSubpage extends StatefulWidget {
  final ActivityTokenParam param;
  final String? parentSpaceId;

  const LeftPanelActivityDetailsSubpage({
    super.key,
    required this.param,
    this.parentSpaceId,
  });

  @override
  State<LeftPanelActivityDetailsSubpage> createState() =>
      _LeftPanelActivityDetailsSubpageState();
}

class _LeftPanelActivityDetailsSubpageState
    extends State<LeftPanelActivityDetailsSubpage> {
  String? _parentId;
  bool _parentPending = true;

  /// Monotonic id for the in-flight parent resolve. Bumped on every
  /// [_resolveParent]; a completion whose captured generation no longer matches
  /// is STALE (the widget moved to a different activity) and must not write its
  /// result, or a slow resolve for activity A could overwrite activity B's pin.
  int _resolveGeneration = 0;

  @override
  void initState() {
    super.initState();
    _resolveParent();
  }

  @override
  void didUpdateWidget(covariant LeftPanelActivityDetailsSubpage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.param.activityId != widget.param.activityId ||
        oldWidget.parentSpaceId != widget.parentSpaceId) {
      setState(() {
        _parentPending = true;
        _parentId = null;
      });
      _resolveParent();
    }
  }

  Future<void> _resolveParent() async {
    // Capture this resolve's generation + the activity it is for; a later resolve
    // (widget changed activities) bumps the generation and any stale completion
    // below is dropped rather than pinning the wrong activity's course.
    final generation = ++_resolveGeneration;
    final activityId = widget.param.activityId;
    if (widget.parentSpaceId != null) {
      setState(() {
        _parentId = widget.parentSpaceId;
        _parentPending = false;
      });
      return;
    }
    // No course selected (e.g. opened from World): find a joined course that
    // includes this activity. Null L2 skips the language filter.
    //
    // Bounded: matchingCourseSpaces reads each joined course's quest outline
    // from the CMS, and those reads are sequential within a course, so a slow
    // or stalled backend could hold the start buttons far longer than a user
    // will wait (#7085, #7159). A miss just means the activity opens
    // unscoped, so cap the whole resolve and fall through on timeout. Mirrors
    // launch_activity_session's bound on the same call.
    try {
      final matches =
          await ActivityCourseResolver.matchingCourseSpaces(
            Matrix.of(context).client,
            activityId,
            null,
          ).timeoutNamed(
            const Duration(seconds: 10),
            'matchingCourseSpaces: activity detail panel',
          );
      // Drop a STALE completion: a newer resolve (different activity) has
      // superseded this one, so its match must not overwrite the current pin.
      if (!mounted || generation != _resolveGeneration) return;
      setState(() {
        // Only pin when exactly one course matches AND the match set is
        // complete; a tie — or a lone survivor of a batch where another
        // course's eligibility couldn't be resolved — is left unscoped rather
        // than attributing source_course_id to a possibly-wrong space.
        _parentId = ActivityCourseResolver.unambiguousCourseId(matches);
        _parentPending = false;
      });
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'activityId': activityId});
      if (mounted && generation == _resolveGeneration) {
        setState(() => _parentPending = false);
      }
    }
  }

  /// The page shows at once, with or without its course: you no longer need
  /// to be in a course to do an activity. It holds its own start until the
  /// lookup ends (#10363).
  @override
  Widget build(BuildContext context) => ActivitySessionStartPage(
    // One page per activity: the phone sheet keeps this panel when another pin
    // is tapped, and nothing of the last activity's page belongs to the next.
    key: ValueKey(widget.param.activityId),
    activityId: widget.param.activityId,
    parentId: _parentId,
    parentPending: _parentPending,
    roomId: widget.param.roomId,
    launch: widget.param.launch,
    // Only a course the URL names scopes the join list; a resolved parent
    // is a guess for attributing a new session, not the map's scope
    // (#9026).
    scopeSessionsToCourse: widget.parentSpaceId != null,
  );
}
